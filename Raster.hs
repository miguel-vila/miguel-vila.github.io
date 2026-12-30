-- | Pixel work that more than one part of the build needs.
module Raster
    ( flattened
    , scaleToWidth
    ) where

import           Codec.Picture
                   ( Image, DynamicImage(..), PixelRGB8(..), PixelRGBA8(..)
                   , convertRGB8, convertRGBA8, imageWidth, imageHeight )
import           Codec.Picture.Types (pixelMap)
import           Codec.Picture.Extra (scaleBilinear)

-- | The image at the given width, with its proportions kept.
scaleToWidth :: Int -> Image PixelRGB8 -> Image PixelRGB8
scaleToWidth w img = scaleBilinear w h img
  where
    h = max 1 (round (fromIntegral (imageHeight img) * ratio))
    ratio = fromIntegral w / fromIntegral (imageWidth img) :: Double

-- | The image without its alpha channel, for a format such as JPEG that has
-- none. Transparency is resolved before any scaling, which would otherwise
-- bleed the colors hidden under it. White is what both themes show behind an
-- image: the light one directly, the dark one through the invert filter it puts
-- over the whole page.
flattened :: DynamicImage -> Image PixelRGB8
flattened dyn
    | transparent dyn = pixelMap onWhite (convertRGBA8 dyn)
    | otherwise       = convertRGB8 dyn
  where
    onWhite (PixelRGBA8 r g b a) = PixelRGB8 (over r a) (over g a) (over b a)
    over c a = fromIntegral
        ((fromIntegral c * fromIntegral a + 255 * (255 - fromIntegral a)) `div` 255 :: Int)

transparent :: DynamicImage -> Bool
transparent dyn = case dyn of
    ImageYA8 _    -> True
    ImageYA16 _   -> True
    ImageRGBA8 _  -> True
    ImageRGBA16 _ -> True
    _             -> False
