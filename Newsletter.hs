{-# LANGUAGE OverloadedStrings #-}
--------------------------------------------------------------------------------
-- | The newsletter of each channel.
--
-- A post is technical or personal: that is its channel. Each channel has a
-- newsletter of its own at Buttondown, so that a reader subscribes to the kind
-- of post that they came for. This module holds all that the site knows of
-- Buttondown: where a reader subscribes, and how the posts that a channel
-- distributes get to its newsletter.
--
-- Buttondown keeps what was done: an email states the address of its post, so
-- a delivery finds the posts that have an email by asking. The repository
-- keeps no record, and a delivery can run again at any time.
module Newsletter
    ( Channel(..)
    , channelName
    , subscribePage
    , subscribeAction
    , Delivery(..)
    , deliverPosts
    , Preview(..)
    , previewPost
      -- * What a delivery decides, apart from the network
    , Feed(..)
    , Post(..)
    , Letter(..)
    , Email(..)
    , EmailState(..)
    , Step(..)
    , parseFeed
    , steps
    ) where

import           Control.Exception (IOException, try)
import           Control.Monad (filterM, forM, forM_, unless, when)
import           Control.Monad.Trans.Class (lift)
import           Control.Monad.Trans.Except (ExceptT(..), except, runExceptT, throwE, withExceptT)
import           Data.Aeson
import           Data.Aeson.Types (Parser, parseEither)
import           Data.Bifunctor (first)
import qualified Data.ByteString.Char8 as BSC
import qualified Data.ByteString.Lazy as LBS
import           Data.Char (toUpper)
import           Data.List (intercalate, isPrefixOf)
import           Data.Maybe (fromMaybe, mapMaybe)
import qualified Data.Text as T
import qualified Data.Text.Lazy as TL
import qualified Data.Text.Lazy.Encoding as TL
import           Data.Text.Encoding.Error (lenientDecode)
import           Data.Time.Clock (NominalDiffTime, UTCTime, addUTCTime, diffUTCTime, getCurrentTime, nominalDay)
import           Data.Time.Format (defaultTimeLocale, formatTime, parseTimeM)
import           Network.HTTP.Client
import           Network.HTTP.Client.TLS (newTlsManager)
import           Network.HTTP.Types.Status (statusCode)
import           System.Directory (doesFileExist)
import           System.Environment (lookupEnv)
import           System.FilePath (takeBaseName)
import qualified Text.XML as X
import           Text.XML.Cursor (Cursor, content, element, fromDocument, ($/))

--------------------------------------------------------------------------------
-- Channels

data Channel = Technical | Personal
    deriving (Eq, Show, Enum, Bounded)

-- | The name of a channel, as an address and a sentence in English have it.
channelName :: Channel -> String
channelName Technical = "technical"
channelName Personal  = "personal"

-- The name of the newsletter of a channel at Buttondown.
newsletter :: Channel -> String
newsletter Technical = "miguel-vila"
newsletter Personal  = "miguel-vila-personal"

-- | The page where a reader subscribes to the newsletter of a channel.
subscribePage :: Channel -> String
subscribePage channel = "https://buttondown.com/" ++ newsletter channel

-- | Where a form on a page of this site sends the address of a new subscriber.
-- A plain form is enough for it, so a page loads nothing of Buttondown.
subscribeAction :: Channel -> String
subscribeAction channel =
    "https://buttondown.com/api/emails/embed-subscribe/" ++ newsletter channel

-- The variable of the environment that holds the key of the newsletter of a
-- channel. A key gives access to one newsletter only.
keyVariable :: Channel -> String
keyVariable channel = map toUpper (channelName channel) ++ "_BUTTONDOWN_API_KEY"

--------------------------------------------------------------------------------
-- What a delivery decides

-- | A feed of the posts that a channel distributes.
data Feed = Feed
    { feedSite  :: String  -- ^ the address of the site, without a last slash
    , feedPosts :: [Post]
    } deriving (Eq, Show)

data Post = Post
    { postAddress :: String   -- ^ where the post is on the site: what tells it from the others
    , postDate    :: UTCTime
    , postLetter  :: Letter
    } deriving (Eq, Show)

-- | What a newsletter shows of a post.
data Letter = Letter
    { letterSubject :: String
    , letterSummary :: String
    , letterBody    :: String  -- ^ HTML
    } deriving (Eq, Show)

-- | An email of a newsletter, as Buttondown has it.
data Email = Email
    { emailId     :: String
    , emailPost   :: Maybe String  -- ^ the address of the post that it is a copy of, if it is one
    , emailState  :: EmailState
    , emailLetter :: Letter
    } deriving (Eq, Show)

data EmailState
    = Scheduled                  -- ^ it waits for its time to be sent
    | Archived (Maybe UTCTime)   -- ^ never sent: an entry of the archive, with the date that it shows
    | Settled                    -- ^ sent, on its way, or held as a draft by the author
    deriving (Eq, Show)

-- | One change to a newsletter.
data Step
    = Send Post UTCTime  -- ^ make the email of a new post, to be sent at the given time
    | Archive Post       -- ^ make the entry of an old post in the archive, under the date of the post
    | Revise Email Post  -- ^ give an email that is not sent yet what its post says now
    | Date Email Post    -- ^ give an entry of the archive the date of its post
    | Withdraw Email     -- ^ cancel an email that is not sent yet
    deriving (Eq, Show)

-- | What brings a newsletter up to date with the feed of its channel.
--
-- A post without an email gets one. Subscribers get it only when the post is
-- new: an old post goes into the archive without a word to them, so that a
-- newsletter starts with the posts that came before it, and a post that
-- starts to be distributed late does not arrive as news.
--
-- The email of a new post waits before it is sent. Until then it follows the
-- post: a correction gets into it, and it is withdrawn when the post leaves
-- the feed. After that the email is left as it is: what a subscriber got
-- cannot change, and the archive shows the post itself, on the site. An
-- email that the author holds as a draft is left alone too.
steps :: UTCTime -> Feed -> [Email] -> [Step]
steps now feed emails = concatMap upToDate (feedPosts feed) ++ map Withdraw abandoned
  where
    upToDate post = case [ email | email <- emails, emailPost email == Just (postAddress post) ] of
        [] | isNew post -> [Send post (addUTCTime timeToCorrect now)]
           | otherwise  -> [Archive post]
        copies          -> mapMaybe (correction post) copies
    correction post email = case emailState email of
        Scheduled     | emailLetter email /= postLetter post -> Just (Revise email post)
        Archived date | date /= Just (postDate post)         -> Just (Date email post)
        _                                                    -> Nothing
    isNew post = diffUTCTime now (postDate post) < stillNews
    -- Only an email that is a copy of a page of this site can be abandoned:
    -- one that the author wrote at Buttondown is not of this feed.
    abandoned =
        [ email
        | email <- emails
        , emailState email == Scheduled
        , Just address <- [emailPost email]
        , (feedSite feed ++ "/") `isPrefixOf` address
        , address `notElem` map postAddress (feedPosts feed) ]

-- How long the email of a new post waits, for the author to correct the post.
timeToCorrect :: NominalDiffTime
timeToCorrect = 60 * 60

-- For how long after its date a post is news to the subscribers. The date of
-- a post is the start of its day, and a post can be published some days
-- after the date in its name.
stillNews :: NominalDiffTime
stillNews = 7 * nominalDay

--------------------------------------------------------------------------------
-- The feed

-- | Reads a feed of this site, as `templates/feed.xml` writes it.
parseFeed :: LBS.ByteString -> Either String Feed
parseFeed bytes = do
    document <- first (\problem -> "it is not XML: " ++ show problem) (X.parseLBS X.def bytes)
    channel  <- one "the feed" "channel" (fromDocument document)
    site     <- textOf "the feed" "link" channel
    posts    <- mapM post (channel $/ element "item")
    return (Feed site posts)
  where
    post item = do
        address <- textOf "an item" "link" item
        let here = "the item of " ++ address
        title     <- textOf here "title" item
        summary   <- textOf here "description" item
        body      <- textOf here "{http://purl.org/rss/1.0/modules/content/}encoded" item
        published <- textOf here "pubDate" item
        date      <- maybe (Left (here ++ " has a date that cannot be read: " ++ published)) Right
                         (parseTimeM True defaultTimeLocale "%a, %d %b %Y %H:%M:%S UT" published)
        return (Post address date (Letter title summary body))

    textOf :: String -> X.Name -> Cursor -> Either String String
    textOf owner name cursor = do
        found <- one owner name cursor
        return (T.unpack (T.strip (T.concat (found $/ content))))

    one :: String -> X.Name -> Cursor -> Either String Cursor
    one owner name cursor = case cursor $/ element name of
        [found] -> Right found
        others  -> Left (owner ++ " has " ++ show (length others) ++ " <"
                         ++ T.unpack (X.nameLocalName name) ++ ">, and must have one")

--------------------------------------------------------------------------------
-- Delivery

-- | If a delivery changes the newsletters, or only says what it would change.
data Delivery = Deliver | Rehearse
    deriving Eq

-- | Brings the newsletter of each channel up to date with the feed of the
-- channel, which is the file that the given function names. Says what it
-- does. Nothing changes in any newsletter unless every one of them could be
-- read: a wrong key stops the delivery before its first change.
deliverPosts :: Delivery -> (Channel -> FilePath) -> IO (Either String ())
deliverPosts delivery feedFile = runExceptT $ do
    manager <- lift newTlsManager
    now     <- lift getCurrentTime
    planned <- forM [minBound .. maxBound] $ \channel ->
        withExceptT ((channelName channel ++ ": ") ++) $ do
            feed    <- readFeed (feedFile channel)
            account <- accountOf manager channel
            emails  <- emailsOf account
            return (channel, account, steps now feed emails)
    forM_ planned $ \(channel, account, changes) -> do
        let say line = lift (putStrLn (channelName channel ++ ": " ++ line))
        when (null changes) (say "the newsletter is up to date")
        forM_ changes $ \change -> do
            say (describe change)
            when (delivery == Deliver) $
                withExceptT ((channelName channel ++ ": ") ++) (carryOut account change)

-- | How the author sees the email of a post before a subscriber does.
data Preview
    = ToAuthor  -- ^ as an email, sent to the author and to nobody else
    | AsHtml    -- ^ as the HTML that Buttondown makes of it to send

-- | Shows the author the email of one post, and gives what to say of it: the
-- HTML, or that the email was sent. The post is named by its source file, and
-- it can be a draft. The given function names the files that have the copies
-- of a channel: a build with the drafts writes the copies of the drafts too.
-- A file that the build did not write is passed over.
--
-- The email is a draft at Buttondown for as long as the preview takes. It
-- does not state the address of its post, so no delivery takes it for the
-- email of the post.
previewPost :: Preview -> (Channel -> [FilePath]) -> FilePath -> IO (Either String String)
previewPost preview copyFiles source = runExceptT $ do
    copies <- fmap concat . forM [minBound .. maxBound] $ \channel -> do
        written <- lift (filterM doesFileExist (copyFiles channel))
        feeds   <- mapM readFeed written
        return [ (channel, post) | feed <- feeds, post <- feedPosts feed, isCopy post ]
    (channel, post) <- case copies of
        [copy] -> return copy
        []     -> throwE (source ++ ": the build has no copy of it. It needs `distribute:`, \
                          \and a build that is newer than it. A draft needs a build with \
                          \the drafts.")
        _      -> throwE (source ++ ": the build has more than one copy with this name: "
                          ++ intercalate ", " (map (postAddress . snd) copies))
    withExceptT ((channelName channel ++ ": ") ++) $ do
        manager <- lift newTlsManager
        account <- accountOf manager channel
        draft   <- newEmail account
            (("status" .= ("draft" :: String)) : letterFields (postLetter post))
        let ofDraft path = api ("emails/" ++ draft ++ path)
        shown   <- lift . runExceptT $ case preview of
            ToAuthor -> do
                author <- authorOf account
                _ <- call account "POST" (ofDraft "/send-draft")
                         (Just (object [ "recipients" .= [author] ]))
                return (channelName channel ++ ": the email of \""
                        ++ letterSubject (postLetter post) ++ "\" was sent to " ++ author ++ " only")
            AsHtml ->
                call account "GET" (ofDraft "/renders?target=email") Nothing
                    >>= decoded (withObject "a rendered email" (.: "content"))
        _       <- call account "DELETE" (ofDraft "") Nothing
        except shown
  where
    -- The page of a post has the name of its source.
    isCopy post = takeBaseName (postAddress post) == takeBaseName source

describe :: Step -> String
describe step = case step of
    Send post time  -> "the email of " ++ titled post ++ " is to be sent at " ++ stamp time
    Archive post    -> titled post ++ " goes into the archive, under " ++ stamp (postDate post)
    Revise _ post   -> "the email of " ++ titled post ++ ", not sent yet, gets the post as it is now"
    Date _ post     -> "the archive entry of " ++ titled post ++ " gets the date " ++ stamp (postDate post)
    Withdraw email  -> "the email " ++ quoted (letterSubject (emailLetter email))
                       ++ ", not sent yet, is withdrawn: its post is not distributed any more"
  where
    titled = quoted . letterSubject . postLetter
    quoted title = "\"" ++ title ++ "\""

readFeed :: FilePath -> ExceptT String IO Feed
readFeed file = do
    bytes <- ExceptT (first unreadable <$> try (LBS.readFile file))
    withExceptT (\problem -> file ++ ": " ++ problem) (except (parseFeed bytes))
  where
    unreadable :: IOException -> String
    unreadable problem = "the feed cannot be read. Build the site first. " ++ show problem

--------------------------------------------------------------------------------
-- Buttondown

-- Access to one newsletter.
data Account = Account Manager BSC.ByteString

-- The account of the newsletter of a channel. The key of one newsletter in
-- the variable of the other would send the posts of a channel to the readers
-- of the other one, so the newsletter that the key opens is checked by name.
accountOf :: Manager -> Channel -> ExceptT String IO Account
accountOf manager channel = do
    stated <- lift (lookupEnv (keyVariable channel))
    key <- case stated of
        Just key | not (null key) -> return key
        _ -> throwE (keyVariable channel ++ " is not set. It is the API key of the \
                     \newsletter " ++ newsletter channel ++ " at Buttondown.")
    let account = Account manager (BSC.pack key)
    opened <- listed (withObject "a newsletter" (.: "username")) account "newsletters"
    unless (opened == [newsletter channel]) $
        throwE ("the key in " ++ keyVariable channel ++ " opens " ++ show (opened :: [String])
                ++ ", and the newsletter of this channel is " ++ show (newsletter channel) ++ ".")
    return account

-- The address of the author of a newsletter: the one that its emails are
-- sent from.
authorOf :: Account -> ExceptT String IO String
authorOf account = do
    stated <- listed (withObject "a newsletter" (.: "email_address")) account "newsletters"
    case filter (not . null) stated of
        [address] -> return address
        _         -> throwE "the newsletter has no address of its author to send a preview to."

emailsOf :: Account -> ExceptT String IO [Email]
emailsOf account = listed email account "emails"
  where
    email = withObject "an email" $ \fields -> do
        status  <- fields .: "status"
        date    <- fields .:? "publish_date"
        subject <- fields .: "subject"
        summary <- fields .:? "description"
        body    <- fields .: "body"
        Email <$> fields .: "id"
              <*> fields .:? "canonical_url"
              <*> pure (stateOf status date)
              <*> pure (Letter subject (fromMaybe "" summary) (fromMaybe body (htmlBody body)))
    -- Only the two states that a delivery changes are told apart. Every
    -- other one is an email to leave as it is.
    stateOf :: String -> Maybe UTCTime -> EmailState
    stateOf "scheduled" _    = Scheduled
    stateOf "imported"  date = Archived date
    stateOf _           _    = Settled

carryOut :: Account -> Step -> ExceptT String IO ()
carryOut account step = case step of
    Send post time -> do
        _ <- created post [ "status" .= ("scheduled" :: String), "publish_date" .= stamp time ]
        return ()
    -- Buttondown refuses a date in the past for a new email, and accepts it
    -- as a change. If the change fails, the next delivery makes it: an entry
    -- with another date than its post gets the date then.
    Archive post -> do
        entry <- created post [ "status" .= ("imported" :: String) ]
        dated entry post
    Date email post   -> dated (emailId email) post
    Revise email post -> changed (emailId email) (letterFields (postLetter post))
    Withdraw email    -> do
        _ <- call account "DELETE" (emailAddress (emailId email)) Nothing
        return ()
  where
    -- The address of its post is what makes an email the email of that post
    -- for the deliveries that follow.
    created :: Post -> [(Key, Value)] -> ExceptT String IO String
    created post state = newEmail account $
        ("canonical_url" .= postAddress post) : letterFields (postLetter post) ++ state
    dated :: String -> Post -> ExceptT String IO ()
    dated entry post = changed entry [ "publish_date" .= stamp (postDate post) ]
    changed :: String -> [(Key, Value)] -> ExceptT String IO ()
    changed entry fields = do
        _ <- call account "PATCH" (emailAddress entry) (Just (object fields))
        return ()
    emailAddress entry = api ("emails/" ++ entry)

-- A new email with the given fields, by its id.
newEmail :: Account -> [(Key, Value)] -> ExceptT String IO String
newEmail account fields = do
    answer <- call account "POST" (api "emails") (Just (object fields))
    decoded (withObject "an email" (.: "id")) answer

letterFields :: Letter -> [(Key, Value)]
letterFields letter =
    [ "subject"     .= letterSubject letter
    , "description" .= letterSummary letter
    , "body"        .= (htmlMark ++ letterBody letter)
    ]

-- Buttondown reads the body of an email as Markdown unless the body starts
-- with this.
htmlMark :: String
htmlMark = "<!-- buttondown-editor-mode: fancy -->"

-- The HTML of a body that was sent with the mark.
htmlBody :: String -> Maybe String
htmlBody body
    | htmlMark `isPrefixOf` body = Just (drop (length htmlMark) body)
    | otherwise                  = Nothing

stamp :: UTCTime -> String
stamp = formatTime defaultTimeLocale "%Y-%m-%dT%H:%M:%SZ"

api :: String -> String
api resource = "https://api.buttondown.com/v1/" ++ resource

-- Every entry of a list of Buttondown, which answers a page at a time.
listed :: (Value -> Parser a) -> Account -> String -> ExceptT String IO [a]
listed entry account resource = pagesFrom (api resource)
  where
    pagesFrom address = do
        answer       <- call account "GET" address Nothing
        (here, next) <- decoded page answer
        (here ++) <$> maybe (return []) pagesFrom next
    page = withObject "a page of a list" $ \fields ->
        (,) <$> (fields .: "results" >>= mapM entry) <*> fields .:? "next"

decoded :: (Value -> Parser a) -> LBS.ByteString -> ExceptT String IO a
decoded parser answer = except . first unexpected $ eitherDecode answer >>= parseEither parser
  where
    unexpected problem = "Buttondown gave an answer that cannot be read: " ++ problem

-- One request to Buttondown. The answer of a request that Buttondown did not
-- accept is a failure, with what Buttondown said of it.
call :: Account -> BSC.ByteString -> String -> Maybe Value -> ExceptT String IO LBS.ByteString
call (Account manager key) verb address body = do
    blank <- maybe (throwE ("not an address: " ++ address)) return (parseRequest address)
    let asked = blank
            { method         = verb
            , requestHeaders =
                [ ("Authorization", "Token " <> key)
                  -- The version of the API that this module was written for.
                , ("X-API-Version", "2026-04-01")
                , ("Content-Type", "application/json") ]
            , requestBody    = RequestBodyLBS (maybe LBS.empty encode body)
            }
        here = BSC.unpack verb ++ " " ++ address
    answer <- ExceptT (first (unreached here) <$> try (httpLbs asked manager))
    let status = statusCode (responseStatus answer)
    unless (status >= 200 && status < 300) $
        throwE (here ++ ": Buttondown answered " ++ show status ++ ". "
                ++ TL.unpack (TL.take 500 (TL.decodeUtf8With lenientDecode (responseBody answer))))
    return (responseBody answer)
  where
    -- The request is left out of the message: it holds the key.
    unreached :: String -> HttpException -> String
    unreached here problem = here ++ ": no answer. " ++ case problem of
        HttpExceptionRequest _ reason -> show reason
        InvalidUrlException _ reason  -> reason
