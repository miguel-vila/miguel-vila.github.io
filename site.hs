--------------------------------------------------------------------------------
{-# LANGUAGE OverloadedStrings #-}
import           Data.Monoid (mappend)
import           Data.List (sortOn, intersperse, intercalate, isPrefixOf, nub, stripPrefix)
import           Hakyll
import           Hakyll.Web.Template.Context (getItemUTC)
import           Hakyll.Core.Compiler.Internal (compilerAsk, compilerLogger)
import qualified Hakyll.Core.Logger as Logger
import           Control.Applicative
import           Control.Exception (IOException, try)
import           Control.Monad (forM_, unless, when)
import           Data.Time.Format (TimeLocale(..), defaultTimeLocale)
import           Data.Maybe
import           Data.Map (fromListWith, keys)
import           Data.Time.Format (formatTime)
import           Data.Time.Clock (UTCTime)
import           Data.Ord (Down(..))

import           Text.Blaze.Html (toHtml, toValue, (!))
import           Text.Blaze.Html.Renderer.String (renderHtml)
import qualified Text.Blaze.Html5 as H
import qualified Text.Blaze.Html5.Attributes as A

import           Text.Pandoc.Definition
import           Text.Pandoc.Shared
import           Text.Pandoc.Options
import           Text.Pandoc.Walk (walkM, walk)

import qualified Data.Map as M
import qualified Data.ByteString as BS
import qualified Data.ByteString.Char8 as BSC
import qualified Data.ByteString.Lazy as LBS
import qualified Data.Text as T
import qualified Data.Text.Encoding as T
import           Data.Word (Word8)
import           Data.Char (isSpace, toLower)
import           System.Directory (findExecutable)
import           System.Environment (getArgs, lookupEnv)
import           System.Exit (ExitCode(..), die)
import           System.FilePath (dropExtension, replaceExtension, takeExtension, (-<.>), (</>))
import           System.IO (IOMode(ReadMode), hSetEncoding, stderr, stdout, utf8, withBinaryFile)
import           Network.URI (URI, escapeURIString, isUnescapedInURI, parseURI, parseURIReference, relativeTo, uriAuthority, uriRegName, uriToString)
import           System.Process (readProcessWithExitCode)
import           Text.HTML.TagSoup (Attribute, Tag(TagOpen, TagClose, TagText), parseTags)
-- NB: only the *type* `Image` is imported (no data constructor) so it does not
-- clash with Pandoc's `Image` inline constructor used in makeImagesResponsive.
import           Codec.Picture
                   ( Image, PixelRGB8(..)
                   , decodeImage, convertRGB8
                   , generateImage, pixelAt, imageWidth, imageHeight )
import           Codec.Picture.Types (convertImage, pixelFold)
import           Codec.Picture.Jpg (encodeJpegAtQuality)
import           Codec.Picture.Extra (crop, scaleBilinear)

import           LinkPreviews
                   ( Card(..), Thumbnail(..), Retry(..)
                   , previewStore, linkPreviewRules, withLinkPreviews
                   , updatePreviewStore )
import           Newsletter
                   ( Channel(..), Delivery(..), Preview(..), channelName, deliverPosts, previewPost
                   , subscribeAction, subscribePage )
import           Raster (flattened, scaleToWidth)
import           Translation
                   ( Role(..), Translated(..), originalOf, readiness, translateCommand
                   , translatedFields, translationOf, translationsIn, unready )

--------------------------------------------------------------------------------
-- Used to specify whether to take all or some of an item list
data ItemCount = All | Only Int
--------------------------------------------------------------------------------

siteUrl = "https://invariante.co"

maybeTake :: ItemCount -> [a] -> [a]
maybeTake All  = id
maybeTake (Only n) = take n

takeRecentFirst n = fmap (maybeTake n) . recentFirst

sortAndGroup assocs = fromListWith (++) [(k, [v]) | (k, v) <- assocs]

--------------------------------------------------------------------------------

serveFilesAt routePattern =
  match routePattern $ do
  route   idRoute
  compile copyFileCompiler

type Year = String

data DateAndYear =
    DateAndYear { date :: UTCTime
                , year :: Year
                }

getTimeInfo :: (MonadFail m, MonadMetadata m) => Identifier -> m DateAndYear
getTimeInfo id = do
    time <- getItemUTC defaultTimeLocale id
    return $ DateAndYear { date =time, year = formatTime defaultTimeLocale "%Y" time }

-- Make images responsive by adding appropriate attributes
makeImagesResponsive :: Pandoc -> Pandoc
makeImagesResponsive = walk processImage
  where
    processImage :: Inline -> Inline
    processImage (Image attr alt (url, title)) =
      Image ("", ["responsive-image"], []) alt (url, title)
    processImage x = x

-- Custom Pandoc compiler with responsive images
responsiveImagesCompiler :: Compiler (Item String)
responsiveImagesCompiler = do
    pandocCompilerWithTransform
        defaultHakyllReaderOptions
        defaultHakyllWriterOptions
        makeImagesResponsive

homepageTag :: Context a
homepageTag = constField "is_homepage" "true"

--------------------------------------------------------------------------------
-- Drafts
--
-- A draft is for its author: it can show what is not fit to publish yet, such
-- as a recording that still has to be censored. So a build leaves the drafts
-- out unless it is asked for them, with `DRAFTS=1`, and the site is published
-- from a build that was not asked. What a draft needs follows from the content
-- of the build, so it is left out with it: its page, its card, and the images
-- that nothing else names.

data Drafts = WithDrafts | WithoutDrafts
    deriving Eq

draftsFromEnvironment :: IO Drafts
draftsFromEnvironment = do
    asked <- lookupEnv "DRAFTS"
    case asked of
        Nothing    -> return WithoutDrafts
        Just "1"   -> return WithDrafts
        Just other -> die ("DRAFTS is " ++ show other ++ ". Set it to 1 to build \
                           \the drafts, or leave it unset.")

draftPattern :: Drafts -> Pattern
draftPattern WithDrafts    = "drafts/*"
draftPattern WithoutDrafts = fromList []

-- The Spanish versions of the posts, and of the drafts when the build has them.
translationPattern :: Drafts -> Pattern
translationPattern WithDrafts    = translationsIn "posts" .||. translationsIn "drafts"
translationPattern WithoutDrafts = translationsIn "posts"

--------------------------------------------------------------------------------
-- Published images
--
-- An image is published when something that reaches a reader names it. One
-- that nothing names stays in the repository.

-- Everything that reaches a reader and can name an image: the content, and the
-- chrome around it.
imageUserPattern :: Drafts -> Pattern
imageUserPattern drafts =
    contentPattern drafts .||. "index.html" .||. "404.html" .||. "templates/*" .||. "css/*"
        .||. "scripts/*" .||. "code/*" .||. "assets/*"
        .||. fromList [previewStore]

-- The images whose path is somewhere in the text of a user. Any text counts,
-- so the image is found in whatever names it: an <img>, the `image:` of a
-- post, a `url()` in a stylesheet.
namedImages :: [FilePath] -> [FilePath] -> IO [FilePath]
namedImages images users = do
    texts <- mapM BS.readFile users
    let mentions = concatMap (startsOf (BSC.pack "images/")) texts
    return [ image | image <- images, any (utf8 image `BS.isPrefixOf`) mentions ]
  where
    utf8 = T.encodeUtf8 . T.pack
    -- The rest of the text from each place where the word is.
    startsOf word text = case BS.breakSubstring word text of
        (_, rest) | BS.null rest -> []
                  | otherwise    -> rest : startsOf word (BS.drop 1 rest)

--------------------------------------------------------------------------------
-- Open Graph social cards
--
-- Every post/draft that declares an `image:` gets a 1200x630 (1.91:1) card
-- generated at build time from that image, compressed well under 1 MB. The
-- template's og:image points at the generated `<name>-og.jpg`. Authors just set
-- `image:` to the real photo; no manual cropping. Non-raster sources (e.g. SVG)
-- keep their original image as the og:image.

ogWidth, ogHeight :: Int
ogWidth  = 1200
ogHeight = 630

ogQuality :: Word8
ogQuality = 80

-- How a source that isn't already 1.91:1 is fit into the card.
--   Cover   = center-crop to fill (punchy; best for photos)
--   Contain = scale whole image to fit, fill the rest (never crops content)
data OgFit = Cover | Contain

-- Site-wide default. Override per post with front matter `og_fit: cover|contain`.
defaultOgFit :: OgFit
defaultOgFit = Cover

parseOgFit :: String -> OgFit
parseOgFit s = case map toLower s of
    "contain" -> Contain
    _         -> Cover

resolveOgFit :: Metadata -> OgFit
resolveOgFit md = maybe defaultOgFit parseOgFit (lookupString "og_fit" md)

-- Content whose `image:` we turn into cards.
ogSourcePattern :: Drafts -> Pattern
ogSourcePattern drafts = "posts/*" .||. "shared-drafts/*" .||. draftPattern drafts

-- Only formats JuicyPixels can decode become cards; others fall back to original.
isRasterImage :: FilePath -> Bool
isRasterImage p =
    map toLower (takeExtension p) `elem`
        [".jpg", ".jpeg", ".png", ".bmp", ".tif", ".tiff", ".gif"]

-- "images/foo.jpeg" -> "images/foo-og.jpg" (works with or without leading slash)
toOgPath :: FilePath -> FilePath
toOgPath p = dropExtension p ++ "-og.jpg"

dropLeadingSlash :: FilePath -> FilePath
dropLeadingSlash ('/':rest) = rest
dropLeadingSlash p          = p

-- The og:image URL for the current item (used in templates/default.html).
ogImageField :: Context a
ogImageField = field "ogimage" $ \item -> do
    mbImg <- getMetadataField (itemIdentifier item) "image"
    case mbImg of
        Just img | isRasterImage img -> return (toOgPath img)
                 | otherwise         -> return img   -- SVG etc.: use original
        Nothing                      -> noResult "no image"

-- Present only when a real 1200x630 card exists (gates og:image:width/height).
ogCardField :: Context a
ogCardField = field "ogcard" $ \item -> do
    mbImg <- getMetadataField (itemIdentifier item) "image"
    case mbImg of
        Just img | isRasterImage img -> return "true"
        _                            -> noResult "no card"

ogContext :: Context a
ogContext = ogImageField `mappend` ogCardField

ogRoute :: Routes
ogRoute = customRoute (toOgPath . toFilePath)

ogCardCompiler :: M.Map FilePath OgFit -> Compiler (Item BS.ByteString)
ogCardCompiler fitMap = do
    path <- toFilePath <$> getUnderlying
    let fit = M.findWithDefault defaultOgFit path fitMap
    src <- itemBody <$> getResourceLBS
    case decodeImage (LBS.toStrict src) of
        Right dyn -> makeItem (LBS.toStrict (encodeCard (renderCard fit (convertRGB8 dyn))))
        Left _    -> makeItem (LBS.toStrict src)

encodeCard :: Image PixelRGB8 -> LBS.ByteString
encodeCard = encodeJpegAtQuality ogQuality . convertImage

renderCard :: OgFit -> Image PixelRGB8 -> Image PixelRGB8
renderCard Cover   = coverCard
renderCard Contain = containCard

-- Center-crop to the target ratio, then scale to exactly 1200x630.
coverCard :: Image PixelRGB8 -> Image PixelRGB8
coverCard img =
    let w       = imageWidth img
        h       = imageHeight img
        target  = fromIntegral ogWidth / fromIntegral ogHeight :: Double
        current = fromIntegral w / fromIntegral h
        (cw, ch)
            | current > target = (round (fromIntegral h * target), h)
            | otherwise        = (w, round (fromIntegral w / target))
        x0 = (w - cw) `div` 2
        y0 = (h - ch) `div` 2
    in scaleBilinear ogWidth ogHeight (crop x0 y0 cw ch img)

-- Scale whole image to fit inside 1200x630, centered on a fill of the image's
-- average color (never crops content).
containCard :: Image PixelRGB8 -> Image PixelRGB8
containCard img =
    let w      = imageWidth img
        h      = imageHeight img
        scale  = min (fromIntegral ogWidth  / fromIntegral w)
                     (fromIntegral ogHeight / fromIntegral h) :: Double
        fw     = max 1 (round (fromIntegral w * scale))
        fh     = max 1 (round (fromIntegral h * scale))
        scaled = scaleBilinear fw fh img
        offX   = (ogWidth  - fw) `div` 2
        offY   = (ogHeight - fh) `div` 2
        bg     = averageColor scaled
        pick x y
            | x >= offX && x < offX + fw && y >= offY && y < offY + fh =
                pixelAt scaled (x - offX) (y - offY)
            | otherwise = bg
    in generateImage pick ogWidth ogHeight

averageColor :: Image PixelRGB8 -> PixelRGB8
averageColor im =
    let (rs, gs, bs, n) = pixelFold acc (0, 0, 0, 0 :: Int) im
        acc (r, g, b, c) _ _ (PixelRGB8 pr pg pb) =
            (r + fromIntegral pr, g + fromIntegral pg, b + fromIntegral pb, c + 1)
        d = max 1 n
    in PixelRGB8 (fromIntegral (rs `div` d))
                 (fromIntegral (gs `div` d))
                 (fromIntegral (bs `div` d))

--------------------------------------------------------------------------------
-- Responsive content images
--
-- Posts embed camera originals many times wider than any layout shows them.
-- Every image wide enough to gain from it gets width-capped copies at build
-- time, and each <img> that points at one gets a `srcset`, so a phone downloads
-- a few hundred KB instead of several MB. Like the Open Graph cards, the copies
-- live only in _site/.

-- Steps of the ladder, ascending. The last one covers the full content column
-- on a 2x display; nothing on the site is ever shown larger.
imageWidths :: [Int]
imageWidths = [480, 960, 1440, 1920]

-- A browser picks from the ladder before it knows the layout, so the slot width
-- is stated here. Narrower slots - floats, galleries - are left to over-state
-- their width: the browser then takes a step larger than it needs, never one
-- too small to stay sharp.
-- markdown.css caps the body at 1000 px and insets the article by 30 px a side.
bodyWidth, contentWidth :: Int
bodyWidth    = 1000
contentWidth = bodyWidth - 60

imageSizes :: String
imageSizes =
    "(max-width: " ++ show bodyWidth ++ "px) 100vw, " ++ show contentWidth ++ "px"

copyQuality :: Word8
copyQuality = 82

-- The pages that are not posts.
pages :: [Identifier]
pages =
    [ "gifts-guide.md", "side-projects.md", "vo2-max-dashboard-privacy.md"
    , "migueos-privacy.md" ]

-- Everything whose body can embed an image.
contentPattern :: Drafts -> Pattern
contentPattern drafts =
    ogSourcePattern drafts .||. translationPattern drafts .||. fromList pages

-- A still image: its size, and the widths of the copies built for it. An image
-- too narrow to gain from copies has none.
-- The source closes the `srcset`: a display that outruns the last copy then
-- still gets the sharpest file there is, as it did before any of this.
data Still = Still
    { sourceWidth  :: Int
    , sourceHeight :: Int
    , copyWidths   :: [Int]
    }

-- What the build knows of an image that content embeds.
data Built
    = Copies Still               -- a still image and its width-capped copies
    | Clip (Maybe (Int, Int))    -- a GIF: its video and poster, see "Clips"
                                 -- below, and its size when the header gives it

-- Keyed by repository path. A still image whose header cannot be read is
-- absent and is served as it is.
type MediaManifest = M.Map FilePath Built

-- Only the images that content embeds are built from: the site chrome - the
-- feed and theme icons - is shown a few pixels wide, under a `sizes` that
-- describes the article column.
mediaManifest :: [FilePath] -> [FilePath] -> IO MediaManifest
mediaManifest images content = do
    embedded <- referencedImages content
    M.fromList . catMaybes <$> mapM entry (filter (`elem` embedded) images)
  where
    entry path = do
        size <- readImageSize path
        return $ if isGif path
            then Just (path, Clip size)
            else still path <$> size
    still path (w, h) = (path, Copies Still
        { sourceWidth  = w
        , sourceHeight = h
        , copyWidths   = takeWhile (worthBuilding w) imageWidths
        })
    -- A step that is almost as wide as the source saves nothing and can even
    -- come out larger than the file it replaces.
    worthBuilding source step = step * 5 <= source * 4

isGif :: FilePath -> Bool
isGif path = map toLower (takeExtension path) == ".gif"

-- Post images are written as raw HTML, so the markdown is read with the same
-- parser that rewrites the rendered page.
referencedImages :: [FilePath] -> IO [FilePath]
referencedImages sources = nub . concat <$> mapM imagesIn sources
  where
    imagesIn path = embeddedPaths <$> BS.readFile path
    embeddedPaths markdown =
        [ path
        | TagOpen name attrs <- parseTags markdown
        , name == BSC.pack "img"
        , Just src <- [lookup (BSC.pack "src") attrs]
        , let path = repositoryPath (BSC.unpack src)
        , "images/" `isPrefixOf` path ]

sourcesAtWidth :: MediaManifest -> Int -> [Identifier]
sourcesAtWidth manifest w =
    [ fromFilePath path
    | (path, Copies still) <- M.toList manifest, w `elem` copyWidths still ]

-- "images/foo.png" -> "images/foo-960.jpg". Also used on the URLs of the
-- rendered page, so it must work on any spelling of the path.
atWidth :: Int -> FilePath -> FilePath
atWidth w path = dropExtension path ++ '-' : show w ++ ".jpg"

resizedImageCompiler :: Int -> Compiler (Item BS.ByteString)
resizedImageCompiler w = do
    bytes <- LBS.toStrict . itemBody <$> getResourceLBS
    -- An image JuicyPixels cannot read keeps its original bytes, so the page
    -- still shows it.
    makeItem (fromMaybe bytes (resizeToWidth w bytes))

-- Copies are JPEG whatever the source is. The screenshots on the site are PNGs
-- that this PNG encoder writes back twice as large as the camera originals it
-- is meant to replace; JPEG keeps their text readable at a tenth of the bytes.
resizeToWidth :: Int -> BS.ByteString -> Maybe BS.ByteString
resizeToWidth w bytes = do
    dyn <- either (const Nothing) Just (decodeImage bytes)
    return . LBS.toStrict . encodeJpegAtQuality copyQuality
           . convertImage . scaleToWidth w . flattened $ dyn

-- Point every <img> at what was built from its image: a still image gains its
-- size, a `srcset` of its copies and the moment to fetch it, a GIF gives way to
-- the <video> of its clip. This runs on the rendered page, after
-- relativizeUrls, because post images are written as raw HTML: they reach
-- Pandoc as opaque raw blocks, never as the Image inline that a walk can see.
serveBuiltMedia :: MediaManifest -> Item String -> Compiler (Item String)
serveBuiltMedia manifest = return . fmap (withTagList (rewrite WithThePage))
  where
    -- The first image or clip of the content is the one most likely to be on
    -- screen when the page opens. The ones after it wait.
    rewrite fetch (TagOpen "img" attrs : rest)
        | Just src   <- lookup "src" attrs
        , Just built <- M.lookup (repositoryPath src) manifest =
            case built of
                Copies still -> TagOpen "img" (stillAttributes fetch src still attrs)
                                    : rewrite WhenNear rest
                -- `<img />` parses as an opening and a closing tag
                Clip size    -> clipTags src size attrs
                                    ++ rewrite WhenNear (dropWhile (== TagClose "img") rest)
    rewrite fetch (tag : rest) = tag : rewrite fetch rest
    rewrite _     []           = []

-- When the browser fetches an image.
data Fetch
    = WithThePage  -- as the page loads
    | WhenNear     -- when the reader scrolls close to it

-- The size reserves the place of the image before it arrives, so that the text
-- under an image that is fetched late does not move. An attribute that the
-- author wrote stands.
stillAttributes :: Fetch -> String -> Still -> [Attribute String] -> [Attribute String]
stillAttributes fetch src still =
    unlessWritten ["srcset"] responsive
        . unlessWritten ["loading"] (fetching fetch)
        . unlessWritten ["width", "height"]
            [("width", show (sourceWidth still)), ("height", show (sourceHeight still))]
  where
    fetching WithThePage = []
    fetching WhenNear    = [("loading", "lazy"), ("decoding", "async")]
    responsive
        | null (copyWidths still) = []
        | otherwise               = [("srcset", srcset), ("sizes", imageSizes)]
    srcset = intercalate ", " $
        [ candidate (atWidth w src) w | w <- copyWidths still ]
        ++ [ candidate src (sourceWidth still) ]
    candidate url w = url ++ " " ++ show w ++ "w"

unlessWritten :: [String] -> [Attribute String] -> [Attribute String] -> [Attribute String]
unlessWritten names added attrs
    | any (isJust . (`lookup` attrs)) names = attrs
    | otherwise                             = attrs ++ added

-- "/images/foo.jpeg" and "../images/foo.jpeg" both name "images/foo.jpeg".
repositoryPath :: String -> FilePath
repositoryPath url = case url of
    '/'             : rest -> repositoryPath rest
    '.' : '/'       : rest -> repositoryPath rest
    '.' : '.' : '/' : rest -> repositoryPath rest
    _                      -> url

--------------------------------------------------------------------------------
-- Clips
--
-- A GIF spends megabytes on a few seconds of screen recording. Each one that
-- content embeds is built into an H.264 video, a fraction of the size and
-- playable in every browser, and the page shows that in place of the GIF. The
-- GIF is still published, for the feed: feed readers drop a <video>.
--
-- No Haskell library encodes H.264, so this is the one part of the build that
-- needs an external tool, ffmpeg.

data ClipFile
    = ClipVideo
    | ClipPoster  -- the first frame, shown until the video plays
    deriving Show

clipSources :: MediaManifest -> [Identifier]
clipSources manifest = [ fromFilePath path | (path, Clip _) <- M.toList manifest ]

-- "images/foo.gif" -> "images/foo.mp4" and "images/foo-poster.jpg". Also used
-- on the URLs of the rendered page, so it must work on any spelling of the path.
clipPath :: ClipFile -> FilePath -> FilePath
clipPath ClipVideo  path = replaceExtension path "mp4"
clipPath ClipPoster path = dropExtension path ++ "-poster.jpg"

clipCompiler :: ClipFile -> Compiler (Item TmpFile)
clipCompiler file = do
    gif         <- getResourceFilePath
    -- ffmpeg picks the output format from the extension
    TmpFile out <- newTmpFile (takeExtension (clipPath file gif))
    built       <- unsafeCompiler (ffmpeg (clipArguments file gif out))
    case built of
        Right () -> makeItem (TmpFile out)
        Left why -> fail why

-- x264's default quality. Lower values are sharper and larger; the small text
-- of a screen recording stops gaining from them here.
clipQuality :: Int
clipQuality = 23

clipArguments :: ClipFile -> FilePath -> FilePath -> [String]
clipArguments file gif out = ["-y", "-v", "error", "-i", gif] ++ encoding ++ [out]
  where
    encoding = case file of
        -- Browsers assume BT.709 for video of this size, so the colors are
        -- converted to it and tagged: left to its defaults, ffmpeg converts
        -- with another matrix and the video plays in colors that are off from
        -- the poster's. `faststart` lets it play before it has fully arrived.
        ClipVideo ->
            [ "-vf", evenSize ++ ",scale=out_color_matrix=bt709,format=yuv420p"
            , "-c:v", "libx264", "-crf", show clipQuality, "-preset", "slow"
            , "-colorspace", "bt709", "-color_primaries", "bt709", "-color_trc", "bt709"
            , "-movflags", "+faststart" ]
        ClipPoster ->
            [ "-vf", evenSize, "-frames:v", "1", "-q:v", "3" ]
    -- H.264 as browsers decode it has even dimensions. A row or column is
    -- dropped, in the poster too so that it has the size of the video, because
    -- rescaling by one pixel would blur every frame. `clipSize` is the same
    -- rule for the size that the page states.
    evenSize = "crop=trunc(iw/2)*2:trunc(ih/2)*2"

-- The size of the video made from a GIF of the given size.
clipSize :: (Int, Int) -> (Int, Int)
clipSize (w, h) = (even' w, even' h)
  where even' n = n - n `mod` 2

-- Run ffmpeg, or say why it could not do the work.
ffmpeg :: [String] -> IO (Either String ())
ffmpeg arguments = do
    found <- findExecutable "ffmpeg"
    case found of
        Nothing  -> return (Left ffmpegMissing)
        Just exe -> do
            ran <- try (readProcessWithExitCode exe arguments "")
            return $ case ran of
                Right (ExitSuccess, _, _)        -> Right ()
                Right (ExitFailure n, _, errors) ->
                    Left ("ffmpeg failed with exit code " ++ show n ++ ":\n" ++ errors)
                Left e ->
                    Left ("ffmpeg could not be run: " ++ show (e :: IOException))

ffmpegMissing :: String
ffmpegMissing =
    "ffmpeg is not installed. The build needs it to turn the GIFs that content \
    \embeds into videos. Install it (macOS: brew install ffmpeg; Debian or \
    \Ubuntu: sudo apt-get install ffmpeg) and build again."

-- The <video> that stands in for the <img> of a GIF. It behaves as the GIF
-- did: it starts by itself, loops and has no sound. The controls are what a GIF
-- lacks: a reader can pause it, step through it and open it full screen, and
-- can start it where the browser does not, as a phone that is saving power.
clipTags :: String -> Maybe (Int, Int) -> [Attribute String] -> [Tag String]
clipTags src size attrs =
    [ TagOpen "video" $
        unlessWritten ["width", "height"] dimensions kept ++ label ++
        [ ("src", clipPath ClipVideo src), ("poster", clipPath ClipPoster src)
        , ("autoplay", ""), ("loop", ""), ("muted", ""), ("playsinline", "")
        , ("controls", "") ]
    , TagClose "video" ]
  where
    kept  = [ attr | attr@(name, _) <- attrs, name `notElem` ["src", "alt"] ]
    label = [ ("aria-label", alt) | Just alt <- [lookup "alt" attrs] ]
    -- As for a still image, the size keeps the place of the video before it
    -- arrives.
    dimensions = case clipSize <$> size of
        Just (w, h) -> [("width", show w), ("height", show h)]
        Nothing     -> []

--------------------------------------------------------------------------------
-- Image headers
--
-- JuicyPixels reports the size of an image only by decoding all of it, which is
-- minutes of work across the images directory and would be paid on every build.
-- The JPEG, PNG and GIF headers are read directly instead. A header that
-- cannot be read means no copies for that image: it is served as it is, as
-- before.

readImageSize :: FilePath -> IO (Maybe (Int, Int))
readImageSize path =
    withBinaryFile path ReadMode $ \h -> headerSize <$> BS.hGet h headerBytes

-- An embedded EXIF thumbnail can push a JPEG's frame header a long way in.
headerBytes :: Int
headerBytes = 256 * 1024

headerSize :: BS.ByteString -> Maybe (Int, Int)
headerSize bs
    | BS.pack [0x89, 0x50, 0x4E, 0x47] `BS.isPrefixOf` bs = pngSize bs
    | BS.pack [0xFF, 0xD8]             `BS.isPrefixOf` bs = jpegSize bs
    | BSC.pack "GIF8"                  `BS.isPrefixOf` bs = gifSize bs
    | otherwise                                           = Nothing

-- The size of the canvas follows the six bytes of the signature.
gifSize :: BS.ByteString -> Maybe (Int, Int)
gifSize bs = (,) <$> littleEndian 2 6 bs <*> littleEndian 2 8 bs

-- The IHDR chunk is first and holds the size in its first eight bytes.
pngSize :: BS.ByteString -> Maybe (Int, Int)
pngSize bs
    | BS.take 4 (BS.drop 12 bs) == BSC.pack "IHDR" =
        (,) <$> bigEndian 4 16 bs <*> bigEndian 4 20 bs
    | otherwise = Nothing

-- Walk the marker segments up to the frame header, which carries the size.
jpegSize :: BS.ByteString -> Maybe (Int, Int)
jpegSize bs = segmentAt 2
  where
    segmentAt i = do
        0xFF   <- byteAt i bs
        j      <- markerAt (i + 1)
        marker <- byteAt j bs
        if isFrameHeader marker
            then (,) <$> bigEndian 2 (j + 6) bs <*> bigEndian 2 (j + 4) bs
            else if hasNoPayload marker
                then segmentAt (j + 1)
                else do
                    len <- bigEndian 2 (j + 1) bs
                    if len < 2 then Nothing else segmentAt (j + 1 + len)
    -- Any number of 0xFF fill bytes may precede a marker.
    markerAt j = do
        b <- byteAt j bs
        if b == 0xFF then markerAt (j + 1) else Just j
    isFrameHeader m = m >= 0xC0 && m <= 0xCF && m `notElem` [0xC4, 0xC8, 0xCC]
    hasNoPayload m = m == 0x01 || (m >= 0xD0 && m <= 0xD9)

byteAt :: Int -> BS.ByteString -> Maybe Word8
byteAt i bs
    | i >= 0 && i < BS.length bs = Just (BS.index bs i)
    | otherwise                  = Nothing

bigEndian :: Int -> Int -> BS.ByteString -> Maybe Int
bigEndian n i bs =
    foldl (\acc b -> acc * 256 + fromIntegral b) 0
        <$> mapM (\k -> byteAt k bs) [i .. i + n - 1]

littleEndian :: Int -> Int -> BS.ByteString -> Maybe Int
littleEndian n i bs =
    foldr (\b acc -> acc * 256 + fromIntegral b) 0
        <$> mapM (\k -> byteAt k bs) [i .. i + n - 1]

--------------------------------------------------------------------------------
-- Link previews
--
-- The cards themselves are the work of the LinkPreviews module. Here is what
-- it has to be told about this site.

-- The addresses the site has been published at. A link to any of them leads to
-- this site.
siteOrigins :: [String]
siteOrigins =
    [ scheme ++ host
    | scheme <- ["https://", "http://"]
    , host   <- ["invariante.co", "miguel-vila.github.io"] ]

-- The path on this site that a link leads to, when it leads to this site and
-- not out of it or to a place in the same page.
sitePath :: String -> Maybe FilePath
sitePath href = case mapMaybe (`stripPrefix` page) siteOrigins of
    path : _ -> Just (dropLeadingSlash path)
    []       -> case page of
        '/' : '/' : _ -> Nothing  -- another host, on the scheme of this page
        '/' : path    -> Just path
        _             -> Nothing
  where
    page = takeWhile (`notElem` ("#?" :: String)) href

-- The card of a link to one of the posts, made from what the post says about
-- itself. Its picture is the social card of the post.
postCard :: String -> Compiler (Maybe Card)
postCard href = case sitePath href of
    Just path | "posts/" `isPrefixOf` path, takeExtension path == ".html" -> do
        posts <- getMatches (fromList [fromFilePath (path -<.> "md")])
        case posts of
            [post] -> cardOf <$> getMetadata post
            _      -> return Nothing
    _ -> return Nothing
  where
    cardOf md = do
        title <- lookupString "title" md
        return Card
            { cardTitle       = title
            , cardDescription = lookupString "description" md
            , cardImage       = socialCard <$> lookupString "image" md
            }
    socialCard image
        | isRasterImage image =
            Thumbnail (toOgPath (dropLeadingSlash image)) ogWidth ogHeight
        -- Its size is not known, and a card lays itself out from the shape of
        -- its picture. The Open Graph shape is the one that crops it least.
        | otherwise = Thumbnail (dropLeadingSlash image) ogWidth ogHeight

-- Every content file, drafts too: a draft is written with its cards in place.
contentFiles :: IO [FilePath]
contentFiles = do
    files <- getRecursiveContents (shouldIgnoreFile defaultConfiguration) "."
    return (filter (matches (contentPattern WithDrafts) . fromFilePath) files)

collectLinkPreviews :: [String] -> IO ()
collectLinkPreviews options = do
    retry <- case options of
        []          -> return KeepUnavailable
        ["--retry"] -> return RetryUnavailable
        _           -> die "usage: site previews [--retry]\n\
                           \  --retry  ask again the pages that gave no card"
    updated <- updatePreviewStore retry (isJust . sitePath) =<< contentFiles
    either die return updated

-- The posts that the build distributed go to the newsletters. It reads the
-- feeds that the build wrote, so it runs after a build, and after the build
-- is published: an email links to the page of its post.
deliverToNewsletters :: [String] -> IO ()
deliverToNewsletters options = do
    run <- case options of
        []                  -> return (deliverPosts Deliver (built . distributionFeed))
        ["--dry-run"]       -> return (deliverPosts Rehearse (built . distributionFeed))
        ["--preview", file] -> return (previewPost ToAuthor (map built . copies) file >>= said)
        ["--render", file]  -> return (previewPost AsHtml (map built . copies) file >>= said)
        _ -> die "usage: site newsletters [--dry-run | --preview FILE | --render FILE]\n\
                 \  --dry-run       say what would change, and change nothing\n\
                 \  --preview FILE  send the email of the post or the draft in FILE\n\
                 \                  to the author only\n\
                 \  --render FILE   write the HTML of that email, as it is sent"
    -- The title of a post can have letters that the encoding of the
    -- environment does not have.
    mapM_ (`hSetEncoding` utf8) [stdout, stderr]
    either die return =<< run
  where
    built = (destinationDirectory defaultConfiguration </>)
    said  = either (return . Left) (fmap Right . putStrLn)
    copies channel = [distributionFeed channel, draftCopies channel]

main :: IO ()
main = do
    arguments <- getArgs
    case arguments of
        "previews" : options -> collectLinkPreviews options
        "newsletters" : options -> deliverToNewsletters options
        "translate" : options   -> translateCommand translationRole options
        _                    -> draftsFromEnvironment >>= hakyll . site

site :: Drafts -> Rules ()
site drafts = do
    -- Publish the images that something in this build names
    images <- map toFilePath <$> getMatches ("images/*" .||. "images/**/*")
    users  <- map toFilePath <$> getMatches (imageUserPattern drafts)
    named  <- preprocess (namedImages images users)
    serveFilesAt (fromList (map fromFilePath named))
    serveFilesAt "code/*"
    serveFilesAt "scripts/*"
    serveFilesAt "assets/*"
    serveFilesAt "fonts/*"
    serveFilesAt "robots.txt"
    serveFilesAt "pgp.txt"
    serveFilesAt "keybase.txt"

    -- Generate 1200x630 Open Graph cards from each post's `image:`
    heroMeta <- getAllMetadata (ogSourcePattern drafts)
    let ogFitMap = M.fromList
            [ (dropLeadingSlash img, resolveOgFit md)
            | (_, md)   <- heroMeta
            , Just img  <- [lookupString "image" md]
            , isRasterImage img ]
    match (fromList (map fromFilePath (M.keys ogFitMap))) $ version "og" $ do
        route   ogRoute
        compile (ogCardCompiler ogFitMap)

    -- Build what the content's images are served from: the width-capped copies
    -- that back each `srcset`, and the video and poster of each GIF
    content  <- map toFilePath <$> getMatches (contentPattern drafts)
    manifest <- preprocess (mediaManifest images content)
    forM_ imageWidths $ \width -> do
        let sources = sourcesAtWidth manifest width
        unless (null sources) $
            match (fromList sources) $ version (show width ++ "w") $ do
                route   (customRoute (atWidth width . toFilePath))
                compile (resizedImageCompiler width)
    let clips = clipSources manifest
    unless (null clips) $
        forM_ [ClipVideo, ClipPoster] $ \file ->
            match (fromList clips) $ version (show file) $ do
                route   (customRoute (clipPath file . toFilePath))
                compile (clipCompiler file)

    linkPreviewRules

    match "css/*" $ do
        route   idRoute
        compile compressCssCompiler

    -- build up tags
    tags <- buildTags "posts/*" (fromCapture "tags/*.html")
    tagsRules tags $ \tag pattern -> do
        let title = "Posts tagged with \"" ++ tag ++ "\""
        route idRoute
        compile $ do
            posts <- recentFirst =<< loadAll pattern
            let ctx = constField "title" title
                      `mappend` listField "posts" postCtx (return posts)
                      `mappend` siteCtx
            makeItem ""
                >>= loadAndApplyTemplate "templates/tag.html" ctx
                >>= loadAndApplyTemplate "templates/default.html" ctx
                >>= relativizeUrls

    let tagsPostCtx = postCtxWithTags tags
    when (drafts == WithDrafts) $ do
        match "drafts/*" $ do
            route $ setExtension "html"
            compile $ responsiveImagesCompiler
                -- For the copy that shows the author the email of the draft.
                >>= saveSnapshot "content"
                >>= originalPage WithoutComments tagsPostCtx
                >>= relativizeUrls
                >>= serveBuiltMedia manifest

        translationRules "drafts" WithoutComments tagsPostCtx manifest

        forM_ [minBound .. maxBound] $ \channel ->
            create [fromFilePath (draftCopies channel)] $
                postFeed (distributionFeedConfig channel) "drafts/*" (copiesOf channel)

        create ["drafts.html"] $ do
            route idRoute
            compile $ do
                posts <- recentFirst =<< loadAll "drafts/*"
                let archiveCtx =
                        listField "posts" postCtx (return posts)  `mappend`
                        constField "title" "Borradores"           `mappend`
                        siteCtx

                makeItem ""
                    >>= loadAndApplyTemplate "templates/drafts.html" archiveCtx
                    >>= loadAndApplyTemplate "templates/default.html" archiveCtx
                    >>= relativizeUrls

    match "shared-drafts/*" $ do
        route $ setExtension "html"
        compile $ responsiveImagesCompiler
            >>= originalPage WithoutComments tagsPostCtx
            >>= relativizeUrls
            >>= serveBuiltMedia manifest

    create ["shared-drafts.html"] $ do
        route idRoute
        compile $ do
            drafts <- recentFirst =<< loadAll "shared-drafts/*"
            let archiveCtx =
                    listField "posts" postCtx (return drafts) `mappend`
                    constField "title" "Shared drafts"           `mappend`
                    siteCtx

            makeItem ""
                >>= loadAndApplyTemplate "templates/post-list.html" archiveCtx
                >>= loadAndApplyTemplate "templates/default.html" archiveCtx
                >>= relativizeUrls


    match "posts/*" $ do
        route $ setExtension "html"
        compile $ checkTranslation drafts >> responsiveImagesCompiler
            -- The feed is made from this snapshot. So it is taken before the
            -- date and the tags, which an item of the feed states by itself,
            -- and before the cards: a feed reader has no use for them.
            >>= saveSnapshot "content"
            >>= originalPage WithComments tagsPostCtx
            >>= relativizeUrls
            >>= serveBuiltMedia manifest

    translationRules "posts" WithComments tagsPostCtx manifest

    forM_ pages (nonPostPage manifest)

    create ["archive.html"] $ do
        route idRoute
        compile $ do
            posts <- recentFirst =<< loadAll "posts/*"
            postsWithYears <- sortAndGroup <$> mapM (\post -> fmap (\timeInfo -> (year timeInfo, (date timeInfo, post))) (getTimeInfo $ itemIdentifier post)) posts
            let years = reverse $ keys postsWithYears
            let postsSortedRecentFirst = map snd . sortOn (Down . fst)
            let postsItemsWithYears = mapM makeItem $ fmap (\year -> (year, postsSortedRecentFirst (postsWithYears M.! year))) years

            let postWithYearsCtx =
                    listField "postsWithYears"
                              (
                                field "year" (return . fst . itemBody) `mappend`
                                listFieldWith "posts" postCtx (return . snd . itemBody)
                              )
                              postsItemsWithYears

            let archiveCtx =
                    postWithYearsCtx `mappend`
                    constField "title" "Blog" `mappend`
                    siteCtx

            makeItem ""
                >>= loadAndApplyTemplate "templates/archive.html" archiveCtx
                >>= loadAndApplyTemplate "templates/default.html" archiveCtx
                >>= relativizeUrls

    match "index.html" $ do
        route idRoute
        compile $ do
            posts <- recentFirst =<< loadAll "posts/*"
            let indexCtx =
                    listField "posts" postCtx (return $ maybeTake (Only 5) posts) `mappend`
                    homepageTag `mappend`
                    siteCtx

            getResourceBody
                >>= applyAsTemplate indexCtx
                >>= loadAndApplyTemplate "templates/default.html" indexCtx
                >>= relativizeUrls

    -- The host shows this page at every address that has no page. Its links
    -- stay absolute: a relative link would start from an address that is not
    -- known here.
    match "404.html" $ do
        route idRoute
        compile $ getResourceBody
            >>= loadAndApplyTemplate "templates/default.html" siteCtx

    match "templates/*" $ compile templateCompiler

    -- The pages that a search engine is to find: all of them but the drafts
    let tagPages = map (tagsMakeId tags . fst) (tagsMap tags)
    rulesExtraDependencies [tagsDependency tags] $ create ["sitemap.xml"] $ do
        route idRoute
        compile $ do
            posts   <- getMatches "posts/*"
            spanish <- getMatches (translationsIn "posts")
            urls    <- mapM sitemapUrl
                (["index.html", "archive.html"] ++ pages ++ posts ++ spanish ++ tagPages)
            makeItem (sitemap urls)

    create ["feed.xml"]         $ postFeed feedConfig "posts/*" (mapM wholePost)
    forM_ [minBound .. maxBound] $ \channel ->
        create [fromFilePath (distributionFeed channel)] $
            postFeed (distributionFeedConfig channel) "posts/*" (copiesOf channel)

--------------------------------------------------------------------------------

nonPostPage manifest name =
    create [ name ] $ do
        route (setExtension ".html")
        compile $ responsiveImagesCompiler
            >>= withLinkPreviews postCard
            >>= loadAndApplyTemplate "templates/default.html" siteCtx
            >>= relativizeUrls
            >>= serveBuiltMedia manifest

draftCtx :: Context String
draftCtx = defaultContext `mappend` activeClassField

postCtx :: Context String
postCtx =
    dateField "date" "%b %d %Y" `mappend`
    dateField "simpleDate" "%b %d" `mappend`
    siteCtx

siteCtx :: Context String
siteCtx =
    canonicalField `mappend`
    ogContext `mappend`
    activeClassField `mappend`
    attributeField `mappend`
    enabledField `mappend`
    defaultContext

-- The address of the page on the published site, which the page declares as
-- the one that search engines and social cards are to use: the site also
-- answers at its older address.
canonicalField :: Context a
canonicalField = field "canonical" $ \item ->
    maybe (noResult "the item has no route") return =<< canonicalOf (itemIdentifier item)

canonicalOf :: Identifier -> Compiler (Maybe String)
canonicalOf page = fmap canonicalUrl <$> getRoute page

-- The home page is the root of the site. The path is escaped because the name
-- of a tag, which can have spaces and accents, is the name of its page.
canonicalUrl :: FilePath -> String
canonicalUrl path = siteUrl ++ "/" ++ escapeURIString isUnescapedInURI page
  where
    page | path == "index.html" = ""
         | otherwise            = path

sitemapUrl :: Identifier -> Compiler String
sitemapUrl page =
    maybe (fail (show page ++ " is in the sitemap and has no route")) return
        =<< canonicalOf page

-- https://www.sitemaps.org/protocol.html
sitemap :: [String] -> String
sitemap urls = unlines $
    [ "<?xml version=\"1.0\" encoding=\"UTF-8\"?>"
    , "<urlset xmlns=\"http://www.sitemaps.org/schemas/sitemap/0.9\">" ]
    ++ [ "  <url><loc>" ++ escapeHtml url ++ "</loc></url>" | url <- urls ]
    ++ [ "</urlset>" ]

-- What Open Graph says of a page that is an article: the day it was published
-- and its tags.
articleContext :: Context String
articleContext =
    dateField "published_date" "%Y-%m-%d" `mappend`
    listFieldWith "article_tags" (field "tag" (return . itemBody) `mappend` attributeField) tagsOf
  where
    tagsOf item = mapM makeItem =<< getTags (itemIdentifier item)

-- A value as it must be written inside an attribute: `$attribute(title)$`.
-- Without it, a quotation mark in the value ends the attribute.
attributeField :: Context a
attributeField = functionField "attribute" $ \arguments _ -> case arguments of
    [value] -> return (escapeHtml value)
    _       -> fail "attribute takes one argument, the value to escape"

-- `$if(enabled(include_plotly))$` holds when the key is set to `true`.
-- `$if(include_plotly)$` holds for any value of the key, `false` too.
enabledField :: Context a
enabledField = functionField "enabled" $ \arguments _ -> case arguments of
    [value] | map toLower value == "true" -> return value
            | otherwise                   -> noResult "the key is not set to true"
    _ -> fail "enabled takes one argument, the key to test"

postCtxWithTags :: Tags -> Context String
postCtxWithTags tags =
    tagPillsField "tags" tags `mappend` articleContext `mappend` commentsField `mappend` postCtx

-- The page that Disqus keeps the comments of. The Spanish version of a post
-- shares the comments of its original, so it is the address of the original.
commentsField :: Context a
commentsField = field "comments_url" $ \item ->
    maybe (noResult "the post has no route") return =<< canonicalOf (itemIdentifier item)

-- Each tag as a pill, instead of Hakyll's comma-separated links.
tagPillsField :: String -> Tags -> Context a
tagPillsField =
    tagsFieldWith getTags renderPill (mconcat . intersperse " ")
  where
    renderPill _   Nothing         = Nothing
    renderPill tag (Just filePath) = Just $
        H.a ! A.class_ "tag__pill" ! A.href (toValue (toUrl filePath)) $ toHtml tag

feedConfig :: FeedConfiguration
feedConfig = FeedConfiguration
    { feedTitle       = "Miguel Vilá"
    , feedDescription = "Miguel Vilá's personal blog"
    , feedAuthorName  = "Miguel Vilá"
    , feedRoot        = siteUrl
    }

distributionFeedConfig :: Channel -> FeedConfiguration
distributionFeedConfig channel = feedConfig
    { feedDescription = "The " ++ channelName channel ++ " posts of Miguel Vilá's blog \
                        \that other platforms carry" }

-- A feed of the posts that the pattern names, newest first. `items` gives
-- what the feed has of them: the body of each item is the content that a
-- reader of the feed gets.
postFeed :: FeedConfiguration -> Pattern -> ([Item String] -> Compiler [Item String]) -> Rules ()
postFeed config source items = do
    route idRoute
    compile $ do
        posts        <- items =<< recentFirst =<< loadAllSnapshots source "content"
        feedTemplate <- loadBody "templates/feed.xml"
        itemTemplate <- loadBody "templates/feed-item.xml"
        renderRssWithTemplates feedTemplate itemTemplate config feedCtx posts

-- An item of a feed has the summary of its post, from the front matter, and
-- its body as `content`.
feedCtx :: Context String
feedCtx = bodyField "content" `mappend` postCtx

--------------------------------------------------------------------------------
-- Channels
--
-- A post is technical or personal, and says which with `channel:`. Each
-- channel has a newsletter of its own (the Newsletter module). The page of a
-- post invites its reader to the newsletter of its channel.

parseChannel :: String -> Either String Channel
parseChannel value = case value of
    "technical" -> Right Technical
    "personal"  -> Right Personal
    _           -> Left ("channel is " ++ show value ++ ". Set it to technical or personal.")

channelOf :: Identifier -> Compiler Channel
channelOf post = either (\problem -> fail (show post ++ ": " ++ problem)) return
    . channelIn =<< getMetadata post

channelIn :: Metadata -> Either String Channel
channelIn metadata =
    maybe (Left "it has no `channel:`. Set it to technical or personal.") parseChannel
        (lookupString "channel" metadata)

otherChannel :: Channel -> Channel
otherChannel Technical = Personal
otherChannel Personal  = Technical

-- The language that a post is written in, from its `lang:`. A translation is
-- in the other one.
data Language = English | Spanish
    deriving Eq

languageOf :: Identifier -> Compiler Language
languageOf post = languageIn <$> getMetadata post

languageIn :: Metadata -> Language
languageIn = maybe English fromTag . lookupString "lang"
  where
    fromTag tag | "es" `isPrefixOf` map toLower tag = Spanish
                | otherwise                         = English

otherLanguage :: Language -> Language
otherLanguage English = Spanish
otherLanguage Spanish = English

-- The BCP 47 tag of a language, as `lang` and `hreflang` state it.
languageTag :: Language -> String
languageTag English = "en"
languageTag Spanish = "es"

-- The words that invite the reader of a post to the newsletter of its channel.
-- They say which of the two newsletters it is, and that there is another.
data Invitation = Invitation
    { invitationHeading :: String
    , invitationAbout   :: String
    , invitationOther   :: String  -- ^ the words of the link to the other newsletter
    , invitationEmail   :: String  -- ^ the label of the field for the address
    , invitationButton  :: String
    }

invitation :: Language -> Channel -> Invitation
invitation English Technical = Invitation
    { invitationHeading = "Get my technical posts by email"
    , invitationAbout   = "This is the newsletter of my technical posts, like this one."
    , invitationOther   = "My personal posts have a newsletter of their own"
    , invitationEmail   = "Email"
    , invitationButton  = "Subscribe"
    }
invitation English Personal = Invitation
    { invitationHeading = "Get my personal posts by email"
    , invitationAbout   = "This is the newsletter of my personal posts, like this one."
    , invitationOther   = "My technical posts have a newsletter of their own"
    , invitationEmail   = "Email"
    , invitationButton  = "Subscribe"
    }
invitation Spanish Technical = Invitation
    { invitationHeading = "Recibe mis posts técnicos por correo"
    , invitationAbout   = "Este es el boletín de mis posts técnicos, como este. \
                          \Los nuevos son en inglés."
    , invitationOther   = "Mis posts personales tienen su propio boletín"
    , invitationEmail   = "Correo"
    , invitationButton  = "Suscribirme"
    }
invitation Spanish Personal = Invitation
    { invitationHeading = "Recibe mis posts personales por correo"
    , invitationAbout   = "Este es el boletín de mis posts personales, como este."
    , invitationOther   = "Mis posts técnicos tienen su propio boletín"
    , invitationEmail   = "Correo"
    , invitationButton  = "Suscribirme"
    }

-- The words around a post, in the language of the post. The navigation of the
-- site stays in English.
data FrameWords = FrameWords
    { frameTimeLocale      :: TimeLocale
    , frameDateFormat      :: String
    , frameAiHeading       :: String  -- ^ the heading of the explanation of `ai_assistance`
    , frameReadIn          :: String  -- ^ the words of a link to a version in this language
    , frameCommentsLoad    :: String  -- ^ the button that loads the comments
    , frameCommentsLoading :: String
    , frameCommentsFailed  :: String
    , frameCommentsNotice  :: String
    , frameCommentsNoScript :: String  -- ^ HTML
    }

frameWords :: Language -> FrameWords
frameWords English = FrameWords
    { frameTimeLocale       = defaultTimeLocale
    , frameDateFormat       = "%b %d %Y"
    , frameAiHeading        = "How AI was used in this post"
    , frameReadIn           = "Read in English"
    , frameCommentsLoad     = "Show the comments"
    , frameCommentsLoading  = "Loading the comments…"
    , frameCommentsFailed   = "The comments did not load. A content blocker can be the cause."
    , frameCommentsNotice   = "Disqus serves the comments. With them, it loads advertising \
                              \and tracking scripts of other companies."
    , frameCommentsNoScript = "Please enable JavaScript to view the " ++ disqusLink "comments powered by Disqus."
    }
frameWords Spanish = FrameWords
    { frameTimeLocale       = spanishTimeLocale
    , frameDateFormat       = "%-d de %B de %Y"
    , frameAiHeading        = "Cómo usé la IA en este post"
    , frameReadIn           = "Leer en español"
    , frameCommentsLoad     = "Mostrar los comentarios"
    , frameCommentsLoading  = "Cargando los comentarios…"
    , frameCommentsFailed   = "Los comentarios no cargaron. Un bloqueador de contenido puede ser la causa."
    , frameCommentsNotice   = "Disqus sirve los comentarios. Con ellos carga publicidad y \
                              \scripts de rastreo de otras empresas."
    , frameCommentsNoScript = "Activa JavaScript para ver los " ++ disqusLink "comentarios de Disqus."
    }

disqusLink :: String -> String
disqusLink text = "<a href=\"https://disqus.com/?ref_noscript\" rel=\"nofollow\">" ++ text ++ "</a>"

-- Only the months: the dates of the frame name no day of the week.
spanishTimeLocale :: TimeLocale
spanishTimeLocale = defaultTimeLocale
    { months = [ (name, take 3 name)
               | name <- [ "enero", "febrero", "marzo", "abril", "mayo", "junio", "julio"
                         , "agosto", "septiembre", "octubre", "noviembre", "diciembre" ] ] }

-- The frame of a page in a language, and the link to the other version of the
-- post, when it has one: the route of that version.
frameContext :: Language -> Maybe FilePath -> Context String
frameContext language other = mconcat
    [ dateFieldWith (frameTimeLocale words') "date" (frameDateFormat words')
    , constField "lang"              (languageTag language)
    , constField "ai_heading"        (frameAiHeading words')
    , constField "comments_load"     (frameCommentsLoad words')
    , constField "comments_loading"  (frameCommentsLoading words')
    , constField "comments_failed"   (frameCommentsFailed words')
    , constField "comments_notice"   (frameCommentsNotice words')
    , constField "comments_noscript" (frameCommentsNoScript words')
    , foldMap otherVersion other
    ]
  where
    words' = frameWords language
    target = otherLanguage language
    otherVersion route = mconcat
        [ constField "translation_url"       ('/' : route)
        , constField "translation_canonical" (canonicalUrl route)
        , constField "translation_lang"      (languageTag target)
        , constField "translation_label"     (frameReadIn (frameWords target))
        , constField "page_lang"             (languageTag language)
        ]

-- Whether the page of a post loads its comments.
data Comments = WithComments | WithoutComments

-- The page of a post in the language it was written in, with the link to its
-- Spanish version when it has one.
originalPage :: Comments -> Context String -> Item String -> Compiler (Item String)
originalPage comments context post = do
    language <- languageOf (itemIdentifier post)
    spanish  <- translationPage (itemIdentifier post)
    postPage comments language (frameContext language spanish `mappend` context) post

-- The page of a post, before its links are made relative: the post in its
-- frame, with the cards of its links, in the layout of the site.
postPage :: Comments -> Language -> Context String -> Item String -> Compiler (Item String)
postPage comments language context post =
    framedPost language context post
        >>= withLinkPreviews postCard
        >>= withComments
        >>= loadAndApplyTemplate "templates/default.html" context
  where
    withComments = case comments of
        WithComments    -> loadAndApplyTemplate "templates/disqus.html" context
        WithoutComments -> return

-- The route of the page of the Spanish version of a post, when it has one.
translationPage :: Identifier -> Compiler (Maybe FilePath)
translationPage post = do
    found <- getMatches (fromList [fromFilePath (translationOf (toFilePath post))])
    case found of
        [translation] -> getRoute translation
        _             -> return Nothing

-- "posts/translations/x.md" -> "es/posts/x.html": the address of the original,
-- under the language of the translation.
spanishRoute :: Routes
spanishRoute = customRoute $ \translation ->
    let path = toFilePath translation
    in  languageTag Spanish </> (fromMaybe path (originalOf path) -<.> "html")

-- The Spanish versions of the posts of a folder. Each is the page of its
-- original, with the words translated: the page is framed as the original
-- is, so its date, tags, picture, scripts and comments are those of the
-- original.
translationRules :: FilePath -> Comments -> Context String -> MediaManifest -> Rules ()
translationRules folder comments context manifest =
    match (translationsIn folder) $ do
        route spanishRoute
        compile $ do
            page     <- getUnderlying
            original <- originalPost page
            words'   <- either (\problem -> fail (show page ++ ": " ++ problem)) return
                            =<< (translatedFields <$> getMetadata original <*> getMetadata page)
            here     <- getRoute page
            there    <- getRoute original
            body     <- responsiveImagesCompiler
            let spanishContext = mconcat
                    [ constField "title" (translatedTitle words')
                    , foldMap (constField "description") (translatedDescription words')
                    , constField "ai_assistance"
                        (translationNotice ++ fromMaybe "" (translatedAiUse words'))
                    , foldMap (constField "canonical" . canonicalUrl) here
                    , frameContext Spanish there
                    , context
                    ]
            framed <- postPage comments Spanish spanishContext (Item original (itemBody body))
            -- The links of the page are made relative to its own address.
            relativizeUrls (Item page (itemBody framed)) >>= serveBuiltMedia manifest

-- The original of a translation: a personal post in English that exists.
originalPost :: Identifier -> Compiler Identifier
originalPost translation = do
    original <- maybe (refuse "it is not in a folder of translations") (return . fromFilePath)
                      (originalOf (toFilePath translation))
    found    <- getMatches (fromList [original])
    when (null found) $
        refuse ("it is the translation of " ++ toFilePath original ++ ", which does not exist")
    role     <- either refuse return . translationRole =<< getMetadata original
    unless (role == Original) $
        refuse ("its original " ++ toFilePath original ++ " is not a personal post in \
                \English: only those have a Spanish version")
    return original
  where
    refuse problem = fail (show translation ++ ": " ++ problem)

-- The first words of the explanation of `ai_assistance` of every Spanish
-- version, before the translated explanation of its original.
translationNotice :: String
translationNotice =
    "<p>Este post fue originalmente escrito en inglés. Esta versión la tradujo un modelo de IA (Claude) \
    \y fue revisada por mí. Las citas de libros son traducciones de la edición que leí.</p>\n"

-- What a post is to translation: a personal post in English has a Spanish
-- version, and a personal post in Spanish shows the model the voice of the
-- author.
translationRole :: Metadata -> Either String Role
translationRole metadata = do
    channel <- channelIn metadata
    return $ case (channel, languageIn metadata) of
        (Personal, English) -> Original
        (Personal, Spanish) -> Sample
        _                   -> Neither

-- A published post that has a Spanish version must have one that the author
-- accepted for the post as it is. The build that is published fails without
-- it. The preview with the drafts only warns: it is where the author reads a
-- translation before accepting it.
checkTranslation :: Drafts -> Compiler ()
checkTranslation drafts = do
    post <- getUnderlying
    role <- either (\problem -> fail (show post ++ ": " ++ problem)) return
                . translationRole =<< getMetadata post
    when (role == Original) $ do
        bytes <- LBS.toStrict . itemBody <$> getResourceLBS
        text  <- either (const (fail (show post ++ " is not UTF-8 text"))) return (T.decodeUtf8' bytes)
        found <- getMatches (fromList [fromFilePath (translationOf (toFilePath post))])
        front <- mapM getMetadata (listToMaybe found)
        forM_ (unready (toFilePath post) (readiness text front)) $ \problem -> case drafts of
            WithoutDrafts -> fail problem
            -- Through the logger of the build: it keeps its lines apart from those
            -- of the items that compile at the same time.
            WithDrafts    -> do
                logger <- compilerLogger <$> compilerAsk
                unsafeCompiler (Logger.message logger ("[WARNING] " ++ problem))

-- A post inside its frame: its date and its tags before it, and after it the
-- invitation to the newsletter of its channel, as a form.
framedPost :: Language -> Context String -> Item String -> Compiler (Item String)
framedPost language context post = do
    channel  <- channelOf (itemIdentifier post)
    let asked = invitation language channel
        invitationContext = mconcat
            [ constField "subscribe_heading"   (invitationHeading asked)
            , constField "subscribe_about"     (invitationAbout asked)
            , constField "subscribe_action"    (subscribeAction channel)
            , constField "subscribe_email"     (invitationEmail asked)
            , constField "subscribe_button"    (invitationButton asked)
            , constField "subscribe_other"     (invitationOther asked)
            , constField "subscribe_other_url" (subscribePage (otherChannel channel))
            ]
    loadAndApplyTemplate "templates/post.html" (invitationContext `mappend` context) post

--------------------------------------------------------------------------------
-- Distribution
--
-- A post goes to other platforms only when its front matter asks for it, with
-- `distribute:`. The posts of a channel that ask are the items of the feed of
-- that channel. A platform imports the feed, and the author copies from it
-- where a platform has no import.

-- How a post goes to the other platforms.
--   FullCopy        = the whole post
--   SummaryWithLink = its description and a link to it, for a post that needs
--                     this site to be read as it was written
data Distribution = FullCopy | SummaryWithLink

parseDistribution :: String -> Either String Distribution
parseDistribution value = case value of
    "full"    -> Right FullCopy
    "summary" -> Right SummaryWithLink
    _         -> Left ("distribute is " ++ show value ++ ". Set it to full or \
                       \summary, or leave it out.")

distributionFeed :: Channel -> FilePath
distributionFeed channel = "distribution-" ++ channelName channel ++ ".xml"

-- The copies of the drafts of a channel, in a file that only a build with the
-- drafts writes. It is apart from the feed of the channel, which the
-- newsletter is made from: a draft must never get there. It is for the
-- preview of the email of a draft.
draftCopies :: Channel -> FilePath
draftCopies channel = "distribution-" ++ channelName channel ++ "-drafts.xml"

-- The copies of the posts of a channel that ask to be distributed.
copiesOf :: Channel -> [Item String] -> Compiler [Item String]
copiesOf channel = fmap catMaybes . mapM (distributed channel)

-- A post as the other platforms get it from the feed of a channel, when the
-- post is of that channel and its front matter asks to be there.
distributed :: Channel -> Item String -> Compiler (Maybe (Item String))
distributed channel post = do
    own      <- channelOf (itemIdentifier post)
    language <- languageOf (itemIdentifier post)
    asked    <- getMetadataField (itemIdentifier post) "distribute"
    case traverse parseDistribution asked of
        Left problem -> fail (show (itemIdentifier post) ++ ": " ++ problem)
        Right (Just FullCopy)        | own == channel -> Just <$> fullCopy language channel post
        Right (Just SummaryWithLink) | own == channel -> Just <$> summaryWithLink language post
        Right _ -> return Nothing

-- What stands for a post away from this site when the post is not to be read
-- there: its description and a link to it.
summaryWithLink :: Language -> Item String -> Compiler (Item String)
summaryWithLink language post = do
    address <- addressOf post
    spanish <- spanishAddressOf post
    asked   <- getMetadataField (itemIdentifier post) "description"
    case asked of
        Nothing -> fail (show (itemIdentifier post) ++ ": distribute is \"summary\" \
                         \and the post has no description to give.")
        Just description -> return . flip itemSetBody post . renderHtml $ do
            H.p (toHtml description)
            H.p (sentenceWithLink betterSeenAt address)
            forM_ spanish (H.p . inSpanish)
  where
    betterSeenAt = case language of
        English -> "This post is better seen at "
        Spanish -> "Este post se ve mejor en "

-- The whole post, between two boxes. A platform shows the copy to readers who
-- do not know this site. So the first box says where the post is from, and
-- the last one invites the reader to the newsletter of its channel, as a link:
-- a form does not work in an email. The boxes state their own colours, as the
-- rest of a post does away from the site, and they keep both from reading as
-- sentences of the post.
fullCopy :: Language -> Channel -> Item String -> Compiler (Item String)
fullCopy language channel post = do
    address <- addressOf post
    spanish <- spanishAddressOf post
    let asked  = invitation language channel
        origin = boxed $ do
            sentenceWithLink readItAt address
            forM_ spanish $ \there -> H.br >> inSpanish there
        invite = boxed $ do
            H.strong (toHtml (invitationHeading asked))
            H.br
            toHtml (invitationAbout asked)
            " "
            H.a ! A.href (toValue (subscribePage channel)) $ toHtml (invitationButton asked)
            "."
    fmap (\whole -> renderHtml origin ++ whole ++ renderHtml invite)
        <$> wholePost (withTagList (embedsAsLinks language) <$> post)
  where
    readItAt = case language of
        English -> "Read this article on my site: "
        Spanish -> "Lee este artículo en mi sitio: "
    -- The space is on both sides of a box: an email puts the copy in a frame
    -- of its own, and a box without it touches the edge of that frame.
    boxed :: H.Html -> H.Html
    boxed = H.div ! A.style
        "background:#f6f6f6;color:#1a1a1a;border:1px solid #ccc;padding:0.75em 1em;margin:1.5em 0"

-- What a post shows of another site, such as a video, is an <iframe>. A mail
-- client shows nothing of it, and no gap tells the reader that the post had
-- more. So in a copy each one becomes a link to what it showed. The feed of
-- all the posts keeps the <iframe>: some feed readers show it.
embedsAsLinks :: Language -> [Tag String] -> [Tag String]
embedsAsLinks language = go
  where
    go (TagOpen "iframe" attributes : rest) =
        maybe [] link (lookup "src" attributes)
            ++ go (drop 1 (dropWhile (/= TagClose "iframe") rest))
    go (tag : rest) = tag : go rest
    go []           = []

    link source =
        [ TagOpen "p" []
        , TagOpen "a" [("href", source)]
        , TagText (seeItAt (maybe source uriRegName (parseURIReference source >>= uriAuthority)))
        , TagClose "a"
        , TagClose "p"
        ]
    seeItAt site = case language of
        English -> "Embedded from " ++ site ++ ": see it there."
        Spanish -> "Insertado desde " ++ site ++ ": míralo allá."

-- The sentence of a copy that leads to the Spanish version of its post.
inSpanish :: URI -> H.Html
inSpanish address =
    H.span ! A.lang "es" $ sentenceWithLink "También puedes leerlo en español: " address

-- The address of the Spanish version of a post on the published site, when
-- the post has one.
spanishAddressOf :: Item a -> Compiler (Maybe URI)
spanishAddressOf post = (>>= parseURI . canonicalUrl) <$> translationPage (itemIdentifier post)

-- A sentence that ends with the address of a post, as a link to it.
sentenceWithLink :: H.Html -> URI -> H.Html
sentenceWithLink opening address = do
    opening
    H.a ! A.href (toValue shown) $ toHtml shown
    "."
  where
    shown = uriToString id address ""

-- The address of a post on the published site.
addressOf :: Item a -> Compiler URI
addressOf post = do
    route <- getRoute (itemIdentifier post)
    maybe (noResult "the post has no address") return (route >>= parseURI . canonicalUrl)

-- A post as a feed reader is to show it: all of it. A reader shows the post
-- away from this site and runs no script. So each address in the post becomes
-- a complete one, and a chart that Plotly was to draw becomes a link to the
-- post, where it is drawn. The reader has no stylesheet of this site either,
-- so the post states the look that it is to keep. The explanation of
-- `ai_assistance` is the end of the post, as it is on its page.
wholePost :: Item String -> Compiler (Item String)
wholePost post = do
    address     <- addressOf post
    language    <- languageOf (itemIdentifier post)
    explanation <- getMetadataField (itemIdentifier post) "ai_assistance"
    tokenStyles <- either fail return . codeTokenStyles =<< loadBody "css/syntax.css"
    let portable = withUrls (absoluteFrom address)
                 . withTagList (selfStyled tokenStyles . scriptless address)
        aiNote explanation = "\n<hr>\n<p><strong>" ++ frameAiHeading (frameWords language)
                             ++ "</strong></p>\n" ++ explanation
    return (itemSetBody (closedCData (portable (itemBody post) ++ maybe "" aiNote explanation)) post)
  where
    -- The templates of the feed put the content in a CDATA section. This
    -- sequence would end the section, so it is split between two of them.
    closedCData = replaceAll "]]>" (const "]]]]><![CDATA[>")

absoluteFrom :: URI -> String -> String
absoluteFrom base address =
    maybe address complete (parseURIReference (escapeURIString isUnescapedInURI address))
  where
    complete reference = uriToString id (reference `relativeTo` base) ""

scriptless :: URI -> [Tag String] -> [Tag String]
scriptless post = go
  where
    go (TagOpen "script" _ : rest) = go (drop 1 (dropWhile (/= TagClose "script") rest))
    go (TagOpen "div" attributes : rest)
        | "plotly-graph-div" `elem` classesOf attributes
        , TagClose "div" : after <- dropWhile blank rest = chartLink ++ go after
    go (tag : rest) = tag : go rest
    go []           = []

    blank (TagText text) = all isSpace text
    blank _              = False

    chartLink =
        [ TagOpen "p" []
        , TagOpen "a" [("href", uriToString id post "")]
        , TagText "An interactive chart: see it in the post."
        , TagClose "a"
        , TagClose "p"
        ]

classesOf :: [Attribute String] -> [String]
classesOf = words . fromMaybe "" . lookup "class"

-- The look that a post states by itself. The page that shows it away from
-- this site has colours that are not known here, so highlighted code and a
-- note state their ground and their text, and each token of the code gets
-- the style that the site gives it. A note is open there, so its invitation
-- to click goes.
selfStyled :: M.Map String String -> [Tag String] -> [Tag String]
selfStyled tokenStyles = go
  where
    go (TagOpen "pre" attributes : rest)
        | "sourceCode" `elem` classesOf attributes
        , (code, after) <- break (== TagClose "pre") rest =
            TagOpen "pre" (styled codeBlock attributes) : map inCode code ++ go after
    go (TagOpen "div" attributes : rest)
        | "note" `elem` classesOf attributes = TagOpen "div" (styled note attributes) : go rest
    go (TagOpen "span" attributes : rest)
        | "clickable" `elem` classesOf attributes = go (drop 1 (dropWhile (/= TagClose "span") rest))
    go (tag : rest) = tag : go rest
    go []           = []

    inCode (TagOpen "code" attributes) = TagOpen "code" (styled plainCode attributes)
    inCode (TagOpen "span" attributes)
        | [token] <- classesOf attributes
        , Just style <- M.lookup token tokenStyles = TagOpen "span" (styled style attributes)
    inCode tag = tag

    -- The colours of the tokens are made for a light ground.
    codeBlock = "background:#efefef;color:#1a1a1a;border:1px solid #000;padding:1em;\
                \white-space:pre-wrap;overflow-wrap:anywhere"
    plainCode = "background:transparent;color:inherit"
    note      = "background:#f4fff4;color:#1a1a1a;border-left:4px solid #383;\
                \margin:0 0 1.5em;padding:1em 1em 0.5em"

    -- A style that the post writes itself stands: it comes last.
    styled style attributes =
        ("style", maybe style ((style ++ ";") ++) (lookup "style" attributes))
            : filter ((/= "style") . fst) attributes

-- The style of each kind of token of highlighted code, by the class that the
-- highlighter gives to the token, as the stylesheet of the site states it.
codeTokenStyles :: String -> Either String (M.Map String String)
codeTokenStyles stylesheet
    | M.null styles = Left "css/syntax.css has no rule of the form \
                           \`.sourceCode span.<token> { ... }`, so the code of a \
                           \post would have no colours away from the site."
    | otherwise     = Right styles
  where
    styles = M.fromList
        [ (token, declarations)
        | rule <- separatedBy '}' stylesheet
        , (selectors, '{' : body) <- [break (== '{') rule]
        , let declarations = trimmed body
        , not (null declarations)
        , selector <- separatedBy ',' selectors
        , Just token <- [stripPrefix ".sourceCode span." (trimmed selector)]
        ]
    trimmed = T.unpack . T.strip . T.pack

separatedBy :: Char -> String -> [String]
separatedBy separator text = case break (== separator) text of
    (part, _ : rest) -> part : separatedBy separator rest
    (part, [])       -> [part]

-- https://groups.google.com/forum/#!searchin/hakyll/if$20class/hakyll/WGDYRa3Xg-w/nMJZ4KT8OZUJ
activeClassField :: Context a
activeClassField = functionField "activeClass" $ \[p] _ -> do
    path <- toFilePath <$> getUnderlying
    return $ if path == p then "active" else path

--------------------------------------------------------------------------------
