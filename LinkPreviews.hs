{-# LANGUAGE OverloadedStrings #-}
-- | Link previews
--
-- A reader who rests the pointer on a link sees a card of the page behind it:
-- its title, a few words about it and a picture. A browser cannot ask another
-- site for these while the reader waits, so the cards are collected ahead of
-- time, by `site previews`, into a store that is committed with its pictures.
-- The build only reads the store. It needs no network, and a site that is down
-- or refuses a machine does not change what is published.
--
-- The build writes each card on its link as `data-preview-*` attributes, and
-- `scripts/main.js` (`initLinkPreviews`) shows it.
module LinkPreviews
    ( Card(..)
    , Thumbnail(..)
    , previewStore
    , linkPreviewRules
    , withLinkPreviews
    , Retry(..)
    , updatePreviewStore
    ) where

import           Control.Applicative ((<|>))
import           Control.Concurrent (threadDelay)
import           Control.Exception (IOException, bracket, try)
import           Control.Monad (foldM, forM_, unless, when)
import           Control.Monad.Trans.Class (lift)
import           Control.Monad.Trans.Except (ExceptT(..), runExceptT)
import           Data.Aeson
                   ( FromJSON(..), ToJSON(..), Object, eitherDecode
                   , eitherDecodeStrict, object, withObject, (.:), (.:?), (.=) )
import           Data.Aeson.Encode.Pretty
                   ( Config(..), Indent(Spaces), defConfig, encodePretty' )
import           Data.Aeson.Types (Parser, parseEither)
import qualified Data.ByteString as BS
import qualified Data.ByteString.Lazy as LBS
import           Data.Char (isAlphaNum, isAscii, toLower)
import           Data.Hashable (hash)
import           Data.List (isInfixOf, isPrefixOf, isSuffixOf, maximumBy, nub, stripPrefix)
import qualified Data.Map as M
import           Data.Maybe (catMaybes, listToMaybe, mapMaybe, maybeToList)
import           Data.Ord (comparing)
import qualified Data.Set as S
import qualified Data.Text as T
import qualified Data.Text.Encoding as T
import           Data.Text.Encoding.Error (lenientDecode)
import           Data.Word (Word8)
import           Numeric (showHex)
import           Network.URI
                   ( URI(..), URIAuth(..), escapeURIString, isUnreserved
                   , parseURI, parseURIReference, relativeTo, uriToString )
import           System.Directory
                   ( createDirectoryIfMissing, doesDirectoryExist, doesFileExist
                   , findExecutable, getTemporaryDirectory, listDirectory
                   , removeFile )
import           System.Exit (ExitCode(..))
import           System.FilePath (takeExtension, (</>), (<.>))
import           System.IO (hClose, hFlush, openBinaryTempFile, stdout)
import           System.Process (readProcessWithExitCode)

import           Codec.Picture (Image, PixelRGB8, decodeImage, imageHeight, imageWidth)
import           Codec.Picture.Jpg (encodeJpegAtQuality)
import           Codec.Picture.Types (convertImage)
-- Hakyll has a `Preview` of its own, a command of `site`
import           Hakyll hiding (Preview)
import           Text.HTML.TagSoup
                   ( Attribute, Tag(TagOpen), canonicalizeTags, innerText
                   , isTagCloseName, isTagOpenName, parseTags )
import           Text.Pandoc (readMarkdown, runPure, writeHtml5String)

import           Raster (flattened, scaleToWidth)

--------------------------------------------------------------------------------
-- Cards

-- | What a reader is shown about the page behind a link.
data Card = Card
    { cardTitle       :: String
    , cardDescription :: Maybe String
    , cardImage       :: Maybe Thumbnail
    }

data Thumbnail = Thumbnail
    { thumbnailPath   :: FilePath  -- ^ from the root of the site, no leading slash
    , thumbnailWidth  :: Int       -- ^ in pixels
    , thumbnailHeight :: Int
    }

-- | The outcome of asking for the card of a page. A page that gave none is
-- kept with the reason, so that it is not asked on every run.
data Preview
    = Preview Card
    | Unavailable String

-- | Keyed by `storeKey`.
type Store = M.Map String Preview

-- | A fragment names a place in a page, and the card is about the page.
storeKey :: String -> String
storeKey = takeWhile (/= '#')

instance ToJSON Thumbnail where
    toJSON thumbnail = object
        [ "path"   .= thumbnailPath thumbnail
        , "width"  .= thumbnailWidth thumbnail
        , "height" .= thumbnailHeight thumbnail ]

instance FromJSON Thumbnail where
    parseJSON = withObject "thumbnail" $ \o ->
        Thumbnail <$> o .: "path" <*> o .: "width" <*> o .: "height"

instance ToJSON Preview where
    toJSON (Unavailable why) = object [ "unavailable" .= why ]
    toJSON (Preview card)    = object $
        ("title" .= cardTitle card) : catMaybes
            [ ("description" .=) <$> cardDescription card
            , ("image" .=)       <$> cardImage card ]

instance FromJSON Preview where
    parseJSON = withObject "preview" $ \o -> do
        unavailable <- o .:? "unavailable"
        case unavailable of
            Just why -> return (Unavailable why)
            Nothing  -> fmap Preview $
                Card <$> o .: "title" <*> o .:? "description" <*> o .:? "image"

--------------------------------------------------------------------------------
-- The store

storePath :: FilePath
storePath = "link-previews.json"

-- | The file that holds the cards. It names the pictures of the cards, which
-- is what gets them published.
previewStore :: Identifier
previewStore = fromFilePath storePath

-- | The directory of the pictures. Nothing else is kept there:
-- `updatePreviewStore` deletes what the store does not name.
thumbnailDirectory :: FilePath
thumbnailDirectory = "images/link-previews"

decodeStore :: LBS.ByteString -> Either String Store
decodeStore = either (Left . (\why -> storePath ++ " cannot be read: " ++ why)) Right
            . eitherDecode

-- Sorted and one value a line, so that a run changes only the lines of the
-- links it worked on.
encodeStore :: Store -> LBS.ByteString
encodeStore store = encodePretty' layout store <> "\n"
  where
    layout = defConfig { confIndent = Spaces 2, confCompare = compare }

--------------------------------------------------------------------------------
-- In the build

-- | Makes the store something a page can depend on: a page is built again when
-- the cards change.
linkPreviewRules :: Rules ()
linkPreviewRules = match (fromList [previewStore]) $ compile getResourceLBS

-- | Writes on each link of the page the card that a reader is shown for it.
-- `ownCard` answers for the links that the site knows better than the store
-- does, such as a link to one of its own posts. A link with the class
-- `no-preview` is left as it is.
withLinkPreviews
    :: (String -> Compiler (Maybe Card)) -> Item String -> Compiler (Item String)
withLinkPreviews ownCard page = do
    stored <- either fail return . decodeStore =<< loadBody previewStore
    let targets = nub (linkTargets (itemBody page))
    own <- M.fromList . catMaybes <$> mapM (\t -> fmap ((,) t) <$> ownCard t) targets
    let cardOf target = M.lookup target own <|> (M.lookup (storeKey target) stored >>= card)
    return (fmap (withTagList (map (carrying cardOf))) page)
  where
    card (Preview found) = Just found
    card (Unavailable _) = Nothing

    carrying cardOf (TagOpen "a" attrs)
        -- `withTagList` leaves character references as they were written
        | Just target <- previewTarget attrs
        , Just found  <- cardOf (unescaped target) =
            TagOpen "a" (attrs ++ cardAttributes found)
    carrying _ tag = tag

    unescaped = innerText . parseTags

-- `withTagList` writes attribute values as they are given.
cardAttributes :: Card -> [Attribute String]
cardAttributes found =
    [ (name, escapeHtml value) | (name, value) <- title : description ++ image ]
  where
    title       = ("data-preview-title", cardTitle found)
    description = [ ("data-preview-description", text)
                  | Just text <- [cardDescription found] ]
    image       = concat
        [ [ ("data-preview-image", '/' : thumbnailPath thumbnail)
          , ("data-preview-image-width", show (thumbnailWidth thumbnail))
          , ("data-preview-image-height", show (thumbnailHeight thumbnail)) ]
        | Just thumbnail <- [cardImage found] ]

-- | Where each link of a rendered page leads, for the links that can have a
-- card. Character references are resolved.
linkTargets :: String -> [String]
linkTargets html =
    [ target
    | TagOpen "a" attrs <- canonicalizeTags (parseTags html)
    , Just target <- [previewTarget attrs] ]

-- The one place that knows how an author asks for no card.
previewTarget :: [Attribute String] -> Maybe String
previewTarget attrs
    | "no-preview" `elem` maybe [] words (lookup "class" attrs) = Nothing
    | otherwise = lookup "href" attrs

--------------------------------------------------------------------------------
-- Collecting the cards

-- | What a run does with the pages that gave no card before.
data Retry = RetryUnavailable | KeepUnavailable

-- | Brings the store up to date with the links in the given content files:
-- asks for the card of each link that has none, drops the cards that nothing
-- links to any more, and leaves the others as they are. `isOwn` tells the links
-- that the site answers for itself. Says what it does as it goes.
updatePreviewStore :: Retry -> (String -> Bool) -> [FilePath] -> IO (Either String ())
updatePreviewStore retry isOwn sources = runExceptT $ do
    curl   <- ExceptT (maybe (Left curlMissing) Right <$> findExecutable "curl")
    stored <- ExceptT readStore
    linked <- ExceptT (fmap (pagesToAsk . concat) . sequence <$> mapM targetsIn sources)
    let kept    = M.restrictKeys stored (S.fromList linked)
        pending = filter (wanted . (`M.lookup` kept)) linked
        dropped = M.size stored - M.size kept
    lift $ do
        when (dropped > 0) $
            putStrLn (show dropped ++ " cards dropped: nothing links to their pages.")
        putStrLn (show (length pending) ++ " pages to ask.")
        (final, refused) <- foldM (ask curl (length pending)) (kept, M.empty)
                                  (zip3 [1 ..] pending (Nothing : map Just pending))
        writeStore final
        removeUnnamedThumbnails final
        putStrLn (summary final)
        unless (M.null refused) $
            putStrLn ("These sites asked to wait: " ++ unwords (M.keys refused)
                      ++ ". Their pages have no entry yet. Run the command again later.")
  where
    pagesToAsk = nub . filter (\t -> isWebLink t && not (isOwn t)) . map storeKey

    wanted Nothing                = True
    wanted (Just (Unavailable _)) = case retry of
        RetryUnavailable -> True
        KeepUnavailable  -> False
    wanted (Just (Preview _))     = False

    -- The store is written after every page, so a run that is stopped keeps
    -- what it has.
    --
    -- `refused` holds, for each site, the pages that it refused since its last
    -- answer. A refusal does not say if the site refuses every page for now or
    -- only that page. The next answer of the site tells: the refusals before it
    -- were about their pages, which then get an entry that says so. Until then
    -- a refused page has no entry, so the next run asks it again.
    ask curl total (store, refused) (n, page, previous) = do
        putStr ("[" ++ show (n :: Int) ++ "/" ++ show total ++ "] " ++ page ++ "\n  ")
        hFlush stdout
        let site          = siteOf page
            refusedBySite = M.findWithDefault [] site refused
        if length refusedBySite >= patience
            then do
                putStrLn "not asked: its site asked to wait"
                return (store, refused)
            else do
                threadDelay (pauseAfter previous page)
                answer <- fetchPreview curl page
                case answer of
                    NotNow why -> do
                        putStrLn ("not now: " ++ why)
                        return (store, M.insert site (page : refusedBySite) refused)
                    Answered preview note -> do
                        putStrLn note
                        forM_ refusedBySite $ \earlier ->
                            putStrLn ("  " ++ earlier ++ ": " ++ refusedPage)
                        let entries = (page, preview)
                                : [ (earlier, Unavailable refusedPage)
                                  | earlier <- refusedBySite ]
                            store'  = M.union (M.fromList entries) store
                        writeStore store'
                        return (store', M.delete site refused)

    refusedPage = "its site answers other pages and refuses this one"

    summary store =
        let cards = length [ () | Preview _ <- M.elems store ]
        in show cards ++ " cards, " ++ show (M.size store - cards)
               ++ " pages without one, in " ++ storePath ++ "."

-- The wait before a request, in microseconds. A post about books links to one
-- site many times in a row, and a site that gets those requests in a burst
-- starts to refuse them, so two requests to the same site are kept well apart.
pauseAfter :: Maybe String -> String -> Int
pauseAfter previous page
    | fmap siteOf previous == Just (siteOf page) = 6000 * 1000
    | otherwise                                  = 400 * 1000

-- How many pages in a row a site can refuse before a run leaves it alone. More
-- than one, because a site can refuse some of its pages always: with one, such a
-- page at the front would keep every run away from the pages behind it.
patience :: Int
patience = 3

-- The host of a page. A page whose address has none is a site of its own.
siteOf :: String -> String
siteOf url = maybe url uriRegName (parseURI url >>= uriAuthority)

curlMissing :: String
curlMissing = "curl is not installed. It is what asks the linked pages for their cards."

isWebLink :: String -> Bool
isWebLink target = any (`isPrefixOf` target) ["http://", "https://"]

readStore :: IO (Either String Store)
readStore = do
    exists <- doesFileExist storePath
    if exists
        then decodeStore . LBS.fromStrict <$> BS.readFile storePath
        else return (Right M.empty)

writeStore :: Store -> IO ()
writeStore = LBS.writeFile storePath . encodeStore

removeUnnamedThumbnails :: Store -> IO ()
removeUnnamedThumbnails store = do
    exists <- doesDirectoryExist thumbnailDirectory
    when exists $ do
        files <- map (thumbnailDirectory </>) <$> listDirectory thumbnailDirectory
        forM_ (filter (`S.notMember` named) files) removeFile
  where
    named = S.fromList
        [ thumbnailPath thumbnail
        | Preview Card { cardImage = Just thumbnail } <- M.elems store ]

-- | Where the links of a content file lead. The file is rendered as the build
-- renders it, so that a link is the same text here and on the page.
targetsIn :: FilePath -> IO (Either String [String])
targetsIn path
    | takeExtension path `notElem` [".md", ".markdown"] =
        return (Left (path ++ " is not markdown, the only content that is read for links."))
    | otherwise = do
        text <- withoutFrontMatter . T.decodeUtf8With lenientDecode <$> BS.readFile path
        let rendered = runPure $
                readMarkdown defaultHakyllReaderOptions text
                    >>= writeHtml5String defaultHakyllWriterOptions
        return $ case rendered of
            Left why   -> Left (path ++ " cannot be read as markdown: " ++ show why)
            Right html -> Right (linkTargets (T.unpack html))

-- Hakyll takes the front matter off a file before Pandoc reads it.
withoutFrontMatter :: T.Text -> T.Text
withoutFrontMatter text = case T.lines text of
    opening : rest | fence opening ->
        T.unlines (drop 1 (dropWhile (not . closing) rest))
    _ -> text
  where
    fence line   = T.stripEnd line == "---"
    closing line = fence line || T.stripEnd line == "..."

--------------------------------------------------------------------------------
-- The card of a page

-- | What came of asking for the card of a page.
data Answer
    = Answered Preview String  -- ^ with a line for the person who runs the command
    | NotNow String            -- ^ the site did not refuse the page, it asked to wait

-- | Asks for the card of a page.
fetchPreview :: FilePath -> String -> IO Answer
fetchPreview curl page = do
    answer <- request curl apiUrl
    case answer of
        Right response | Just why <- askedToWait response -> return (NotNow why)
        _ -> uncurry Answered <$> preview (answer >>= succeeded >>= reader)
  where
    (apiUrl, reader) = source page

    preview described = case described of
        Left why    -> return (unavailable why)
        Right found -> case tidy (foundTitle found) of
            Nothing    -> return (unavailable "the page has no title")
            Just title -> do
                image <- maybe (return (Left "the page names no image"))
                               (fetchThumbnail curl page) (foundImage found)
                let description = shortened <$> (tidy =<< foundDescription found)
                return $ case (description, image) of
                    (Nothing, Left why) ->
                        unavailable ("the page gives only a title, and " ++ why)
                    (_, Right thumbnail) ->
                        (Preview (Card title description (Just thumbnail)), "card")
                    (_, Left why) ->
                        (Preview (Card title description Nothing), "card with no image: " ++ why)

    unavailable why = (Unavailable why, "no card: " ++ why)

-- The statuses that say "later" and nothing about the page: too many requests,
-- a server that is busy, and the 202 with which a firewall holds back a client
-- that asked too much.
askedToWait :: Response -> Maybe String
askedToWait response
    | responseStatus response `elem` [202, 429, 503] =
        Just ("HTTP " ++ show (responseStatus response))
    | otherwise = Nothing

-- What a page says about itself, as it came.
data Found = Found
    { foundTitle       :: String
    , foundDescription :: Maybe String
    , foundImage       :: Maybe String  -- an absolute URL
    }

-- One line of text, or nothing when there is none.
tidy :: String -> Maybe String
tidy text = case unwords (words text) of
    ""      -> Nothing
    cleaned -> Just cleaned

-- A card has room for a few lines.
shortened :: String -> String
shortened text
    | length text <= limit = text
    | otherwise = case words (take limit text) of
        []      -> "…"
        fitting -> unwords (init fitting) ++ " …"
  where
    limit = 280

-- | The address to ask for the card of a page, and how to read the answer.
-- Most pages describe themselves in their own HTML. The sites below do not
-- give a description to a machine that asks for the page. Wikipedia and
-- YouTube have an API that does. IMDb has none that is open, so a film is
-- looked up by its IMDb id on TMDB: the card of an IMDb link holds the words
-- and the poster that TMDB has for the film.
source :: String -> (String, Response -> Either String Found)
source page = case parseURI page of
    Just uri | Just site <- uriRegName <$> uriAuthority uri -> onSite site (uriPath uri)
    _ -> itself
  where
    itself = (page, pageMetadata)

    onSite site path
        | ".wikipedia.org" `isSuffixOf` site
        , Just name <- stripPrefix "/wiki/" path
        , not (null name) =
            ( "https://" ++ site ++ "/api/rest_v1/page/summary/" ++ concatMap slash name
            , wikipediaSummary )
        | site `elem` ["www.youtube.com", "youtube.com", "m.youtube.com", "youtu.be"] =
            ( "https://www.youtube.com/oembed?format=json&url="
                  ++ escapeURIString isUnreserved page
            , youtubeEmbed )
        | site `elem` ["www.imdb.com", "imdb.com", "m.imdb.com"]
        , Just rest <- stripPrefix "/title/" path
        , film@('t' : 't' : _ : _) <- takeWhile isAlphaNum rest =
            ( "https://www.themoviedb.org/redirect?external_source=imdb_id&external_id=" ++ film
            , pageMetadata )
        | otherwise = itself

    -- A page name is one segment of the API path
    slash '/' = "%2F"
    slash c   = [c]

wikipediaSummary :: Response -> Either String Found
wikipediaSummary = jsonAnswer $ \o -> do
    thumbnail <- o .:? "thumbnail"
    Found <$> o .: "title" <*> o .:? "extract" <*> traverse (.: "source") thumbnail

-- oEmbed has no description. The name of the channel says the most.
youtubeEmbed :: Response -> Either String Found
youtubeEmbed = jsonAnswer $ \o ->
    Found <$> o .: "title" <*> o .:? "author_name" <*> o .:? "thumbnail_url"

jsonAnswer :: (Object -> Parser Found) -> Response -> Either String Found
jsonAnswer parser response =
    eitherDecodeStrict (responseBody response)
        >>= parseEither (withObject "answer" parser)

-- | Open Graph first, since it is what a page writes for exactly this use,
-- then what Twitter cards and plain HTML give. Some sites cut the text of
-- their cards after a few words, so a text that is whole goes before one that
-- is cut, wherever it comes from.
pageMetadata :: Response -> Either String Found
pageMetadata response
    | not ("html" `isInfixOf` map toLower (responseType response)) =
        Left ("not an HTML page (" ++ responseType response ++ ")")
    | otherwise = case fullest (named ["og:title", "twitter:title"] ++ titleElement) of
        Nothing    -> Left "the page has no title"
        Just title -> Right Found
            { foundTitle       = title
            , foundDescription =
                fullest (named ["og:description", "twitter:description", "description"])
            , foundImage       =
                listToMaybe (named ["og:image", "twitter:image", "twitter:image:src"])
                    >>= absolute
            }
  where
    tags  = canonicalizeTags (parseTags (decoded response))
    metas = [ (map toLower name, content)
            | TagOpen "meta" attrs <- tags
            , Just name    <- [lookup "property" attrs <|> lookup "name" attrs]
            , Just content <- [lookup "content" attrs] ]
    -- What the page gives under these names, in their order
    named = mapMaybe (\name -> lookup name metas >>= tidy)
    titleElement = case dropWhile (not . isTagOpenName "title") tags of
        _ : rest -> maybeToList (tidy (innerText (takeWhile (not . isTagCloseName "title") rest)))
        []       -> []
    -- An image can be named from where the page is, which is where the
    -- redirects ended
    absolute reference = do
        relative <- parseURIReference reference
        base     <- parseURI (responseUrl response)
        return (uriToString id (relative `relativeTo` base) "")

-- | The first text that its site did not cut short. When all are cut, the one
-- that keeps the most.
fullest :: [String] -> Maybe String
fullest texts = case (filter (not . cut) texts, texts) of
    (whole : _, _) -> Just whole
    ([], [])       -> Nothing
    ([], _)        -> Just (maximumBy (comparing length) texts)
  where
    cut text = any (`isSuffixOf` text) ["…", "..."]

-- The text of a page. Nearly every page is UTF-8; the ones that say they are
-- Latin-1 are read as that, and nothing else is told apart.
decoded :: Response -> String
decoded response
    | any (`isInfixOf` map toLower (responseType response)) ["8859-1", "1252"] =
        T.unpack (T.decodeLatin1 (responseBody response))
    | otherwise =
        T.unpack (T.decodeUtf8With lenientDecode (responseBody response))

--------------------------------------------------------------------------------
-- Pictures

-- A card is 320 CSS pixels wide, and this is sharp on the displays that show
-- three device pixels for two of those.
thumbnailBox :: Int
thumbnailBox = 480

thumbnailQuality :: Word8
thumbnailQuality = 82

-- | Saves a copy of the image that fits a card. The copy is what the site
-- serves: the reader's browser then asks the other site for nothing.
fetchThumbnail :: FilePath -> String -> String -> IO (Either String Thumbnail)
fetchThumbnail curl page imageUrl = do
    answer <- request curl imageUrl
    case answer >>= succeeded >>= readable of
        Left why  -> return (Left why)
        Right dyn -> do
            let image = fitted (flattened dyn)
                path  = thumbnailDirectory </> thumbnailName page <.> "jpg"
            createDirectoryIfMissing True thumbnailDirectory
            LBS.writeFile path (encodeJpegAtQuality thumbnailQuality (convertImage image))
            return (Right (Thumbnail path (imageWidth image) (imageHeight image)))
  where
    readable response = either (const (Left unreadable)) Right
                               (decodeImage (responseBody response))
    unreadable = "its image is in a format that cannot be read"

-- Inside the box, and never larger than it came.
fitted :: Image PixelRGB8 -> Image PixelRGB8
fitted image
    | width < w = scaleToWidth width image
    | otherwise = image
  where
    w = imageWidth image
    h = imageHeight image
    width = max 1 (minimum [w, thumbnailBox, (w * thumbnailBox) `div` h])

-- A name that a person can match to its page, with a number that keeps two
-- pages from getting the same one.
thumbnailName :: String -> String
thumbnailName page = take 60 (dashed readable) ++ "-" ++ showHex number ""
  where
    readable = map (\c -> if isAscii c && isAlphaNum c then toLower c else '-')
                   (dropScheme page)
    dropScheme url = maybe url id (stripPrefix "https://" url <|> stripPrefix "http://" url)
    dashed = foldr (\c rest -> if c == '-' && take 1 rest == "-" then rest else c : rest) ""
    number = fromIntegral (hash page) :: Word

--------------------------------------------------------------------------------
-- Requests

data Response = Response
    { responseStatus :: Int
    , responseType   :: String         -- ^ the Content-Type header
    , responseUrl    :: String         -- ^ where the redirects ended
    , responseBody   :: BS.ByteString
    }

succeeded :: Response -> Either String Response
succeeded response
    | status >= 200 && status < 300 = Right response
    | otherwise                     = Left ("HTTP " ++ show status)
  where
    status = responseStatus response

-- No name or address of the site is sent: only what a page needs to answer.
userAgent :: String
userAgent = "link-preview-fetcher/1.0"

-- | Asks for an address, following redirects. `Left` says why there is no
-- answer at all; an answer with an error status is still an answer.
request :: FilePath -> String -> IO (Either String Response)
request curl url = do
    directory <- getTemporaryDirectory
    bracket (openBinaryTempFile directory "link-preview")
            (\(path, _) -> removeFile path) $ \(path, handle) -> do
        hClose handle
        ran <- try (readProcessWithExitCode curl (arguments path) "")
        case ran of
            Left e ->
                return (Left ("curl could not be run: " ++ show (e :: IOException)))
            Right (ExitFailure _, _, errors) ->
                return (Left (firstSentence errors))
            Right (ExitSuccess, written, _) -> case lines written of
                [status, mediaType, final] | [(code, "")] <- reads status ->
                    Right . Response code mediaType final <$> BS.readFile path
                _ -> return (Left "curl gave an answer that cannot be read")
  where
    -- curl follows some errors with advice on how to get around them
    firstSentence errors = case lines errors of
        line : _ -> T.unpack (fst (T.breakOn ". " (T.pack (unwords (words line)))))
        []       -> "curl failed and did not say why"
    arguments path =
        [ "--silent", "--show-error", "--location", "--compressed"
        , "--proto", "=http,https", "--proto-redir", "=http,https"
        , "--connect-timeout", "10", "--max-time", "30"
        , "--max-filesize", "10000000"
        , "--user-agent", userAgent
        , "--output", path
        , "--write-out", "%{http_code}\\n%{content_type}\\n%{url_effective}\\n"
        , "--", url ]
