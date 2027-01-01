{-# LANGUAGE OverloadedStrings #-}
{-# OPTIONS_GHC -Wall -Werror #-}
--------------------------------------------------------------------------------
-- | The Spanish version of a post.
--
-- A personal post in English is an original: it has a Spanish version on a
-- page of its own. The translation is a Markdown file beside the posts, in
-- `translations/`, under the file name of its original. It holds only what is
-- translated: the body, and the title, the description and the explanation of
-- `ai_assistance`. Its page takes every other fact from the original. A
-- translation is always in the other language of the two, so its place says
-- its language.
--
-- A model writes the translation (`site translate`) while the author writes,
-- never in a build. The author reads it, corrects it and accepts it (`site
-- translate --accept`), which writes the fingerprint of the original into the
-- translation. An original is ready to be published when that fingerprint
-- agrees with it as it is now: a change of the original makes its translation
-- out of date until it is translated again or accepted again. A change of the
-- translation alone makes nothing out of date.
module Translation
    ( -- * Where a translation is
      translationOf
    , originalOf
    , translationsIn
      -- * What a post is to translation
    , Role(..)
      -- * Whether an original is ready
    , Readiness(..)
    , readiness
    , unready
      -- * What the front matter of a translation says
    , Translated(..)
    , translatedFields
      -- * The command
    , translateCommand
      -- * Apart from the network, for the tests
    , Fingerprint(..)
    , fingerprint
    , withFingerprint
    , Translation(..)
    , renderTranslation
    , checkedTranslation
    , request
    , readAnswer
    ) where

import           Control.Exception (IOException, try)
import           Control.Monad (filterM, forM, unless, when)
import           Control.Monad.Trans.Class (lift)
import           Control.Monad.Trans.Except (ExceptT(..), except, runExceptT, throwE, withExceptT)
import           Crypto.Hash (SHA256(..), hashWith)
import           Data.Aeson
import qualified Data.Aeson.Key as Key
import qualified Data.Aeson.KeyMap as KeyMap
import           Data.Aeson.Types (Parser, parseEither)
import           Data.Bifunctor (first)
import qualified Data.ByteString as BS
import qualified Data.ByteString.Char8 as BSC
import qualified Data.ByteString.Lazy as LBS
import           Data.Either (lefts)
import           Data.List (intercalate, isPrefixOf, sortOn)
import           Data.Ord (Down(..))
import qualified Data.Set as S
import qualified Data.Text as T
import qualified Data.Text.Encoding as T
import           Data.Text.Encoding.Error (lenientDecode)
import qualified Data.Yaml as Yaml
import           Hakyll (Metadata, Pattern, defaultHakyllReaderOptions, fromGlob, lookupString)
import           Hakyll.Core.Provider.Metadata (parsePage)
import           Network.HTTP.Client
                   ( HttpException(..), Manager
                   , Request(method, requestBody, requestHeaders, responseTimeout)
                   , RequestBody(..), httpLbs, parseRequest, responseBody, responseStatus
                   , responseTimeoutMicro )
import           Network.HTTP.Client.TLS (newTlsManager)
import           Network.HTTP.Types.Status (statusCode)
import           System.Directory (createDirectoryIfMissing, doesFileExist, listDirectory)
import           System.Environment (lookupEnv)
import           System.Exit (die, exitFailure)
import           System.FilePath (normalise, splitDirectories, takeDirectory, takeExtension, takeFileName, (</>))
import           System.IO (hPutStrLn, hSetEncoding, stderr, stdout, utf8)
import           Text.HTML.TagSoup (Tag(TagOpen), parseTags)
import           Text.Pandoc.Class (runPure)
import           Text.Pandoc.Definition (Block(..), Format(..), Inline(..), Pandoc)
import           Text.Pandoc.Readers.Markdown (readMarkdown)
import           Text.Pandoc.Walk (query)

--------------------------------------------------------------------------------
-- Where a translation is

translationsFolder :: FilePath
translationsFolder = "translations"

-- | "posts/x.md" -> "posts/translations/x.md"
translationOf :: FilePath -> FilePath
translationOf original =
    takeDirectory original </> translationsFolder </> takeFileName original

-- | "posts/translations/x.md" -> "posts/x.md". Nothing for a file that is not
-- in a folder of translations.
originalOf :: FilePath -> Maybe FilePath
originalOf translation
    | takeFileName folder == translationsFolder =
        Just (takeDirectory folder </> takeFileName translation)
    | otherwise = Nothing
  where
    folder = takeDirectory translation

-- | The translations of the posts of a folder: "posts" -> "posts/translations/*".
translationsIn :: FilePath -> Pattern
translationsIn folder = fromGlob (folder </> translationsFolder </> "*")

--------------------------------------------------------------------------------
-- What a post is to translation

-- | The site says what each post is, from its front matter.
data Role
    = Original  -- ^ it has a Spanish version
    | Sample    -- ^ the author wrote it in Spanish: it shows the model their voice
    | Neither
    deriving (Eq, Show)

--------------------------------------------------------------------------------
-- The fingerprint of an original

-- | The front matter key of a translation that holds the fingerprint of the
-- original that the author accepted it for.
fingerprintKey :: String
fingerprintKey = "source_fingerprint"

-- | The SHA-256 of an original, in hexadecimal. Only its words count: a change
-- of white space alone, as a paragraph wrapped again, keeps the fingerprint.
newtype Fingerprint = Fingerprint String
    deriving (Eq, Show)

fingerprint :: T.Text -> Fingerprint
fingerprint = Fingerprint . show . hashWith SHA256 . T.encodeUtf8 . T.unwords . T.words

-- | The text of a translation with the given fingerprint, in place of the one
-- that it had. The rest of the text stays as it is.
withFingerprint :: Fingerprint -> T.Text -> Either String T.Text
withFingerprint (Fingerprint value) text = case T.lines text of
    "---" : rest | (fields, "---" : body) <- break (== "---") rest ->
        Right . T.unlines $
            ["---"] ++ filter (not . isFingerprint) fields
            ++ [T.pack (fingerprintKey ++ ": " ++ value), "---"] ++ body
    _ -> Left "it does not start with a front matter between two lines of ---"
  where
    isFingerprint = T.isPrefixOf (T.pack (fingerprintKey ++ ":"))

--------------------------------------------------------------------------------
-- Whether an original is ready

data Readiness
    = Ready
    | Untranslated  -- ^ it has no translation
    | Unaccepted    -- ^ the author did not accept its translation
    | Outdated      -- ^ it changed after the author accepted its translation
    deriving (Eq, Show)

-- | The readiness of an original, from its text and the front matter of its
-- translation, when it has one.
readiness :: T.Text -> Maybe Metadata -> Readiness
readiness _ Nothing = Untranslated
readiness original (Just translation) = case lookupString fingerprintKey translation of
    Nothing -> Unaccepted
    Just accepted
        | Fingerprint accepted == fingerprint original -> Ready
        | otherwise                                    -> Outdated

-- | Why an original is not ready, with the commands that make it ready.
unready :: FilePath -> Readiness -> Maybe String
unready original state = case state of
    Ready        -> Nothing
    Untranslated -> Just $
        original ++ " has no Spanish version. Run `" ++ toTranslate ++ "`, review "
        ++ translation ++ ", then run `" ++ toAccept ++ "`."
    Unaccepted   -> Just $
        "The Spanish version of " ++ original ++ " is not accepted. Review "
        ++ translation ++ ", then run `" ++ toAccept ++ "`."
    Outdated     -> Just $
        original ++ " changed after its Spanish version was accepted. Run `"
        ++ toTranslate ++ "` to translate it again and review " ++ translation
        ++ ". When the change keeps the meaning, run `" ++ toAccept ++ "` instead."
  where
    translation = translationOf original
    toTranslate = command [original]
    toAccept    = command ["--accept", original]

command :: [String] -> String
command arguments = unwords ("stack exec site -- translate" : arguments)

--------------------------------------------------------------------------------
-- What the front matter of a translation says

-- | The words of the front matter of an original, translated.
data Translated = Translated
    { translatedTitle       :: String
    , translatedDescription :: Maybe String
    , translatedAiUse       :: Maybe String  -- ^ the explanation of `ai_assistance`, as HTML
    } deriving (Eq, Show)

-- | The front matter of a translation, read against the front matter of its
-- original. A translation translates what its original states, and states
-- nothing more: its page takes every other fact from the original.
translatedFields :: Metadata -> Metadata -> Either String Translated
translatedFields original translation = do
    unless (null unknown) $
        Left ("it states " ++ intercalate ", " unknown ++ ". A translation states only "
              ++ intercalate ", " allowed ++ ": its page takes the rest from its original.")
    title <- maybe (Left "it has no title") Right (lookupString "title" translation)
    Translated title <$> asInOriginal "description" <*> asInOriginal "ai_assistance"
  where
    allowed  = ["title", "description", "ai_assistance", fingerprintKey]
    unknown  = filter (`notElem` allowed) (map Key.toString (KeyMap.keys translation))
    asInOriginal key = case (lookupString key original, lookupString key translation) of
        (Just _,  Just value) -> Right (Just value)
        (Nothing, Nothing)    -> Right Nothing
        (Just _,  Nothing)    -> Left ("it has no " ++ key ++ ", and its original has one")
        (Nothing, Just _)     -> Left ("it has " ++ key ++ ", and its original has none")

--------------------------------------------------------------------------------
-- A translation as a file

data Translation = Translation
    { translationFields :: Translated
    , translationBody   :: T.Text  -- ^ Markdown
    } deriving (Eq, Show)

-- | The file of a translation, without a fingerprint: the author has not
-- accepted it yet.
renderTranslation :: Translation -> T.Text
renderTranslation (Translation fields body) =
    "---\n" <> foldMap entry front <> "---\n\n" <> T.stripEnd body <> "\n"
  where
    front =
        [ ("title",         Just (translatedTitle fields))
        , ("description",   translatedDescription fields)
        , ("ai_assistance", translatedAiUse fields) ]
    -- One key at a time, in this order. The encoder quotes what YAML would
    -- read otherwise, and writes a text of several lines as a block.
    entry (key, value) = maybe "" (yamlEntry key) value
    yamlEntry key value =
        T.decodeUtf8With lenientDecode (Yaml.encode (object [Key.fromString key .= value]))

-- | What a translation must keep of its original as it is.
data Kept = Kept
    { keptAddresses :: S.Set T.Text  -- ^ where its links, images and embeds lead
    , keptCode      :: [T.Text]      -- ^ its code blocks
    } deriving Eq

-- | A translation, checked against its original: the build reads its front
-- matter as `translatedFields` does, and it keeps the addresses and the code
-- of its original.
checkedTranslation :: T.Text -> T.Text -> Either String ()
checkedTranslation originalText translationText = do
    (originalFront, originalBody) <- page originalText
    (front, body)                 <- page translationText
    fields       <- translatedFields originalFront front
    keptOriginal <- keptIn originalBody (lookupString "ai_assistance" originalFront)
    keptHere     <- keptIn body (translatedAiUse fields)
    let lost  = S.difference (keptAddresses keptOriginal) (keptAddresses keptHere)
        added = S.difference (keptAddresses keptHere) (keptAddresses keptOriginal)
    unless (S.null lost && S.null added) $
        Left ("its addresses are not those of its original. Lost: " ++ listed lost
              ++ ". Added: " ++ listed added ++ ".")
    unless (keptCode keptOriginal == keptCode keptHere) $
        Left "its code blocks are not those of its original"
  where
    page text = first (\problem -> "its front matter cannot be read: " ++ show problem)
                      (parsePage (T.unpack text))
    listed addresses
        | S.null addresses = "none"
        | otherwise        = intercalate ", " (map T.unpack (S.toList addresses))

-- The body is Markdown with raw HTML, and the explanation of `ai_assistance`
-- is HTML: Pandoc reads both, as the build does.
keptIn :: String -> Maybe String -> Either String Kept
keptIn body aiUse = do
    document <- first (\problem -> "its Markdown cannot be read: " ++ show problem)
                      (runPure (readMarkdown defaultHakyllReaderOptions text))
    return Kept
        { keptAddresses = query targets document <> foldMap htmlAddresses (query rawHtml document)
        , keptCode      = query codeBlock document
        }
  where
    text = T.pack (body ++ maybe "" ("\n\n" ++) aiUse)

    targets :: Inline -> S.Set T.Text
    targets (Link _ _ (url, _))  = S.singleton url
    targets (Image _ _ (url, _)) = S.singleton url
    targets _                    = S.empty

    rawHtml :: Pandoc -> [T.Text]
    rawHtml document = query rawBlock document ++ query rawInline document
    rawBlock (RawBlock (Format "html") html) = [html]
    rawBlock _                               = []
    rawInline (RawInline (Format "html") html) = [html]
    rawInline _                                = []

    htmlAddresses html = S.fromList
        [ value
        | TagOpen _ attributes <- parseTags html
        , (name, value) <- attributes
        , name `elem` ["href", "src", "poster"] ]

    codeBlock :: Block -> [T.Text]
    codeBlock (CodeBlock _ code) = [code]
    codeBlock _                  = []

--------------------------------------------------------------------------------
-- The request to the model and its answer

model :: String
model = "claude-fable-5-2"

-- Ample for the longest post and the thinking before it. An answer that
-- reaches it is cut, and nothing is written.
maxTokens :: Int
maxTokens = 32000

-- | The request for the translation of an original, with the guide of the
-- author and samples of their Spanish.
request :: T.Text -> [(FilePath, T.Text)] -> FilePath -> T.Text -> Value
request guide samples path original = object
    [ "model"         .= model
    , "max_tokens"    .= maxTokens
    , "output_config" .= object
        [ "effort" .= ("high" :: String)
        , "format" .= object [ "type" .= ("json_schema" :: String), "schema" .= answerSchema ] ]
      -- The instructions, the guide and the samples are the same for every
      -- post, so a run over several posts reads them from the cache.
    , "system"        .=
        [ object [ "type" .= ("text" :: String), "text" .= instructions
                 , "cache_control" .= object [ "type" .= ("ephemeral" :: String) ] ] ]
    , "messages"      .=
        [ object [ "role" .= ("user" :: String), "content" .= tagged "post" path original ] ]
    ]
  where
    instructions = T.unlines
        [ "You translate the posts of a personal blog from English into Spanish. The author \
          \wrote them in English. They will review your translation, correct it and publish \
          \it beside the English post, on a page of its own, for readers who do not read \
          \English. It must read as if the author had written it in Spanish."
        , ""
        , "A post is a Markdown file with raw HTML and a YAML front matter. Give back:"
        , "- title and description: the translations of the front matter keys of those \
          \names. description is null when the post has none."
        , "- ai_assistance: the translation of the front matter key ai_assistance, which \
          \is HTML, with the same tags. It is null when the post has none."
        , "- body: the translation of the body of the post, all that follows the front \
          \matter, as Markdown."
        , ""
        , "Translate the text that a reader reads: prose, headings, the text of links, the \
          \alt of images, captions. Keep the rest as it is, because the site checks it: \
          \code, the addresses of links and images, the tags and attributes of the raw \
          \HTML, and the Markdown structure."
        , ""
        , "Follow the translation guide of the author, in <guide>. Each <sample> is a post \
          \that the author wrote in Spanish: write in its voice and register. Do not \
          \translate the samples, and do not use their content."
        , ""
        , "<guide>"
        , guide
        , "</guide>"
        ]
        <> T.unlines [ tagged "sample" file text | (file, text) <- samples ]
    tagged name file text =
        "<" <> name <> " file=\"" <> T.pack file <> "\">\n" <> text <> "\n</" <> name <> ">"

answerSchema :: Value
answerSchema = object
    [ "type"                 .= ("object" :: String)
    , "additionalProperties" .= False
    , "required"             .= (["title", "description", "ai_assistance", "body"] :: [String])
    , "properties"           .= object
        [ "title"         .= text
        , "description"   .= nullable
        , "ai_assistance" .= nullable
        , "body"          .= text ]
    ]
  where
    text     = object [ "type" .= ("string" :: String) ]
    nullable = object [ "anyOf" .= [ text, object [ "type" .= ("null" :: String) ] ] ]

-- | The translation in an answer of the Messages API, or why there is none.
readAnswer :: LBS.ByteString -> Either String Translation
readAnswer answer = do
    message <- first ("the answer cannot be read: " ++) (eitherDecode answer >>= parseEither stopped)
    case message of
        Finished text ->
            first ("the translation in the answer cannot be read: " ++)
                  (eitherDecode (LBS.fromStrict (T.encodeUtf8 text)) >>= parseEither translation)
        Cut -> Left ("the answer was cut at the limit of " ++ show maxTokens ++ " tokens")
        Refused category explanation -> Left $
            "the model refused the request" ++ maybe "" (\c -> " (" ++ c ++ ")") category
            ++ maybe "" (": " ++) explanation
        Stopped reason -> Left ("the answer stopped for the reason " ++ show reason)
  where
    translation = withObject "a translation" $ \fields -> do
        translated <- Translated <$> fields .: "title" <*> fields .: "description"
                                 <*> fields .: "ai_assistance"
        Translation translated <$> fields .: "body"

-- How an answer ended.
data Stop
    = Finished T.Text                    -- ^ its text
    | Cut                                -- ^ at the limit of tokens
    | Refused (Maybe String) (Maybe String)  -- ^ the category and the explanation
    | Stopped String

stopped :: Value -> Parser Stop
stopped = withObject "a message" $ \message -> do
    reason <- message .: "stop_reason"
    case reason :: String of
        "end_turn"   -> Finished . T.concat <$> (mapM textOf =<< message .: "content")
        "max_tokens" -> return Cut
        "refusal"    -> do
            details <- message .:? "stop_details"
            case details of
                Nothing -> return (Refused Nothing Nothing)
                Just d  -> Refused <$> d .:? "category" <*> d .:? "explanation"
        other        -> return (Stopped other)
  where
    -- The blocks of thinking come before the text, and say nothing here.
    textOf = withObject "a block" $ \block -> do
        kind <- block .: "type"
        if kind == ("text" :: String) then block .: "text" else return ""

--------------------------------------------------------------------------------
-- The Messages API

-- Access to the API.
data Client = Client Manager BSC.ByteString

clientFromEnvironment :: ExceptT String IO Client
clientFromEnvironment = do
    stated <- lift (lookupEnv "ANTHROPIC_API_KEY")
    key <- case stated of
        Just key | not (null key) -> return key
        _ -> throwE "ANTHROPIC_API_KEY is not set. It is the key of the Claude API \
                    \that `site translate` uses."
    manager <- lift newTlsManager
    return (Client manager (BSC.pack key))

-- One request. The answer of a request that the API did not accept is a
-- failure, with what the API said of it.
ask :: Client -> Value -> ExceptT String IO LBS.ByteString
ask (Client manager key) body = do
    blank <- maybe (throwE ("not an address: " ++ endpoint)) return (parseRequest endpoint)
    let asked = blank
            { method          = "POST"
            , requestHeaders  =
                [ ("x-api-key", key)
                  -- The version of the API that this module was written for.
                , ("anthropic-version", "2026-10-21")
                , ("content-type", "application/json") ]
            , requestBody     = RequestBodyLBS (encode body)
              -- The model can think for minutes before it answers.
            , responseTimeout = responseTimeoutMicro (30 * 60 * 1000000)
            }
    answer <- ExceptT (first unreached <$> try (httpLbs asked manager))
    let status = statusCode (responseStatus answer)
    unless (status == 200) $
        throwE ("the Claude API answered " ++ show status ++ ": " ++ apiError (responseBody answer))
    return (responseBody answer)
  where
    endpoint = "https://api.anthropic.com/v1/messages"
    -- The request is left out of the message: it holds the key.
    unreached problem = "the Claude API gave no answer: " ++ case problem of
        HttpExceptionRequest _ reason -> show reason
        InvalidUrlException _ reason  -> reason
    apiError answer = either (const (take 500 (T.unpack (T.decodeUtf8With lenientDecode (LBS.toStrict answer)))))
                             id (eitherDecode answer >>= parseEither described)
    described = withObject "an error" $ \whole -> do
        problem <- whole .: "error"
        kind    <- problem .: "type"
        text    <- problem .: "message"
        return (kind ++ ": " ++ text)

--------------------------------------------------------------------------------
-- The command

-- The guide of the author: rules and a glossary.
guideFile :: FilePath
guideFile = "docs/translation-guide.md"

-- How many of the newest posts in Spanish show the model the voice of the
-- author.
sampleCount :: Int
sampleCount = 3

-- The folders of the posts that can have a translation: the published posts
-- and the drafts.
postFolders :: [FilePath]
postFolders = ["posts", "drafts"]

-- A post as the command reads it.
data Post = Post
    { postPath  :: FilePath
    , postText  :: T.Text
    , postFront :: Metadata
    }

-- All that a translation needs besides its original.
data Translator = Translator
    { translatorClient  :: Client
    , translatorGuide   :: T.Text
    , translatorSamples :: [(FilePath, T.Text)]
    }

-- | `site translate`. The site says what each post is.
translateCommand :: (Metadata -> Either String Role) -> [String] -> IO ()
translateCommand roleOf arguments = do
    -- A post can have letters that the encoding of the environment does not have.
    mapM_ (`hSetEncoding` utf8) [stdout, stderr]
    case arguments of
        []                 -> translateOutdated roleOf
        ["--accept", file] -> finish (accept roleOf file)
        ["--check", file]  -> finish (check roleOf file)
        [file] | not ("-" `isPrefixOf` file) -> finish (translateNamed roleOf file)
        _ -> die $ unlines
            [ "usage: site translate [FILE | --accept FILE | --check FILE]"
            , "  (nothing)      translate each published post whose Spanish version is"
            , "                 absent or out of date"
            , "  FILE           translate the post or the draft in FILE"
            , "  --accept FILE  record that the Spanish version of FILE is accepted for"
            , "                 FILE as it is now"
            , "  --check FILE   fail when FILE is not ready to be published" ]
  where
    finish run = either die return =<< runExceptT run

translateNamed :: (Metadata -> Either String Role) -> FilePath -> ExceptT String IO ()
translateNamed roleOf file = do
    post       <- readOriginal roleOf file
    translator <- translatorFor roleOf
    written    <- translateInto translator post
    lift (putStrLn written)

-- Each published original whose translation is absent or out of date. A
-- translation that waits for the review of the author is left alone: it would
-- lose the corrections.
translateOutdated :: (Metadata -> Either String Role) -> IO ()
translateOutdated roleOf = do
    found <- runExceptT $ do
        posts <- postsIn roleOf "posts"
        forM [ post | (post, Original) <- posts ] $ \post -> (,) post <$> translationState post
    case found of
        Left problem -> die problem
        Right states -> do
            let waiting = [ postPath post | (post, Unaccepted) <- states ]
                pending = [ post | (post, state) <- states, state `elem` [Untranslated, Outdated] ]
            mapM_ (\path -> putStrLn ("waits for review: " ++ translationOf path)) waiting
            if null pending
                then putStrLn "No published post needs a new Spanish version."
                else do
                    started <- runExceptT (translatorFor roleOf)
                    translator <- either die return started
                    results <- forM pending $ \post -> do
                        result <- runExceptT (translateInto translator post)
                        either (hPutStrLn stderr) putStrLn result
                        return result
                    unless (null (lefts results)) $ do
                        hPutStrLn stderr (show (length (lefts results)) ++ " of "
                                          ++ show (length results) ++ " translations failed.")
                        exitFailure

-- Write the translation of an original. It says what it wrote, or why it
-- wrote nothing.
translateInto :: Translator -> Post -> ExceptT String IO String
translateInto translator post = withExceptT ((postPath post ++ ": ") ++) $ do
    let asked = request (translatorGuide translator) (translatorSamples translator)
                        (postPath post) (postText post)
    answer     <- ask (translatorClient translator) asked
    translated <- except (readAnswer answer)
    let text = renderTranslation translated
    except (first ("the translation fails the check, and is not written: " ++)
                  (checkedTranslation (postText post) text))
    let target = translationOf (postPath post)
    lift (createDirectoryIfMissing True (takeDirectory target))
    writeText target text
    return ("wrote " ++ target ++ ". Review it, then run `"
            ++ command ["--accept", postPath post] ++ "`.")

accept :: (Metadata -> Either String Role) -> FilePath -> ExceptT String IO ()
accept roleOf file = do
    post <- readOriginal roleOf file
    let target = translationOf (postPath post)
    present <- lift (doesFileExist target)
    unless present $
        throwE (postPath post ++ " has no Spanish version. Run `" ++ command [postPath post] ++ "` first.")
    text <- readText target
    withExceptT ((target ++ " cannot be accepted: ") ++) $ do
        except (checkedTranslation (postText post) text)
        accepted <- except (withFingerprint (fingerprint (postText post)) text)
        writeText target accepted
    lift (putStrLn ("accepted " ++ target ++ " for " ++ postPath post ++ " as it is now"))

-- The rule of the build, for a post that is about to be published.
check :: (Metadata -> Either String Role) -> FilePath -> ExceptT String IO ()
check roleOf file = do
    post <- readPost file
    role <- except (first ((postPath post ++ ": ") ++) (roleOf (postFront post)))
    when (role == Original) $ do
        state <- translationState post
        maybe (return ()) throwE (unready (postPath post) state)

translationState :: Post -> ExceptT String IO Readiness
translationState post = do
    let target = translationOf (postPath post)
    present <- lift (doesFileExist target)
    front <- if present
        then Just <$> (except . parsed target =<< readText target)
        else return Nothing
    return (readiness (postText post) front)

translatorFor :: (Metadata -> Either String Role) -> ExceptT String IO Translator
translatorFor roleOf = do
    client <- clientFromEnvironment
    guide  <- readText guideFile
    posts  <- postsIn roleOf "posts"
    -- The newest first: a file name starts with the date of its post.
    let samples = take sampleCount (sortOn (Down . postPath) [ post | (post, Sample) <- posts ])
    return (Translator client guide [ (postPath post, postText post) | post <- samples ])

-- The posts of a folder, with what each is. A translation is never among
-- them: it is in a folder of its own.
postsIn :: (Metadata -> Either String Role) -> FilePath -> ExceptT String IO [(Post, Role)]
postsIn roleOf folder = do
    names <- ExceptT (first (unreadable folder) <$> try (listDirectory folder))
    files <- lift (filterM doesFileExist [ folder </> name | name <- names, isMarkdown name ])
    forM files $ \file -> do
        post <- readPost file
        role <- except (first ((file ++ ": ") ++) (roleOf (postFront post)))
        return (post, role)
  where
    isMarkdown name = takeExtension name `elem` [".md", ".markdown"]

-- A post that has a Spanish version, named by the author.
readOriginal :: (Metadata -> Either String Role) -> FilePath -> ExceptT String IO Post
readOriginal roleOf file = do
    post <- readPost file
    role <- except (first ((postPath post ++ ": ") ++) (roleOf (postFront post)))
    unless (role == Original) $
        throwE (postPath post ++ " is not a personal post in English: only those have a Spanish version.")
    return post

readPost :: FilePath -> ExceptT String IO Post
readPost file = do
    let path = normalise file
    unless (takeDirectory path `elem` postFolders && length (splitDirectories path) == 2) $
        throwE (file ++ " is not a post or a draft: a file directly in "
                ++ intercalate " or " (map (++ "/") postFolders) ++ ".")
    text  <- readText path
    front <- except (parsed path text)
    return (Post path text front)

parsed :: FilePath -> T.Text -> Either String Metadata
parsed path text =
    first (\problem -> path ++ ": its front matter cannot be read: " ++ show problem)
          (fst <$> parsePage (T.unpack text))

readText :: FilePath -> ExceptT String IO T.Text
readText path = do
    bytes <- ExceptT (first (unreadable path) <$> try (BS.readFile path))
    except (first (const (path ++ " is not UTF-8 text.")) (T.decodeUtf8' bytes))

writeText :: FilePath -> T.Text -> ExceptT String IO ()
writeText path text =
    ExceptT (first (\problem -> path ++ " was not written: " ++ show (problem :: IOException))
                   <$> try (BS.writeFile path (T.encodeUtf8 text)))

unreadable :: FilePath -> IOException -> String
unreadable path problem = path ++ " cannot be read: " ++ show problem
