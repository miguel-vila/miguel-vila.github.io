{-# LANGUAGE OverloadedStrings #-}
-- What the translation of a post decides, apart from the network: where a
-- translation is, the fingerprint, the readiness of an original, the check of
-- a translation, the request and the reading of the answer. The requests to
-- the Claude API are not tested here.
module Main (main) where

import           Control.Monad (forM, unless)
import           Data.Aeson (Value(..), object, (.=), encode)
import qualified Data.Aeson.KeyMap as KeyMap
import qualified Data.ByteString.Lazy as LBS
import           Data.Either (isLeft)
import           Data.List (isInfixOf)
import qualified Data.Text as T
import qualified Data.Text.Encoding as T
import           Hakyll (Metadata)
import           Hakyll.Core.Provider.Metadata (parsePage)
import           System.Exit (exitFailure)

import           Translation

main :: IO ()
main = do
    results <- forM cases $ \(name, passed) -> do
        putStrLn ((if passed then "ok    " else "FAILED ") ++ name)
        return passed
    unless (and results) exitFailure

cases :: [(String, Bool)]
cases =
    [ ("a translation is in the translations folder of its original",
       translationOf "drafts/2026-01-01-x.md" == "drafts/translations/2026-01-01-x.md")
    , ("the original of a translation is in the folder above it",
       originalOf "posts/translations/2026-01-01-x.md" == Just "posts/2026-01-01-x.md")
    , ("a post is not a translation", originalOf "posts/2026-01-01-x.md" == Nothing)
    , ("the fingerprint ignores white space",
       fingerprint original == fingerprint rewrapped)
    , ("the fingerprint follows the words", fingerprint original /= fingerprint reworded)
    , ("accepting writes the fingerprint and keeps the text", accepted == Right expectedAccepted)
    , ("accepting again replaces the fingerprint",
       (withFingerprint (Fingerprint "new") =<< accepted) == Right expectedAcceptedAgain)
    ]
    ++
    [ (name, readiness originalText translation == expectedReadiness)
    | (name, originalText, translation, expectedReadiness) <- readinesses ]
    ++
    [ ("an original that is not ready names the commands that make it ready",
       maybe False (\message -> all (`isInfixOf` message) expectedCommands)
             (unready "drafts/x.md" Untranslated))
    , ("a ready original has nothing to do", unready "posts/x.md" Ready == Nothing)
    ]
    ++
    [ (name, either (const (Left ())) (const (Right ())) (translatedFields originalOne front) == expected)
    | (name, originalOne, front, expected) <- fieldCases ]
    ++
    [ (name, isLeft (checkedTranslation original (renderTranslation translation)) == expectedRefusal)
    | (name, translation, expectedRefusal) <- checks ]
    ++
    [ ("the request asks the chosen model for the words of the schema", requestIsExpected)
    , ("the request gives the guide, the samples and the post", requestHasInputs)
    ]
    ++
    [ (name, either (const (Left ())) (Right . translationBody) (readAnswer answer) == expected)
    | (name, answer, expected) <- answers ]

--------------------------------------------------------------------------------
-- An original and its translation

original :: T.Text
original = T.unlines
    [ "---"
    , "title: Montréal"
    , "channel: personal"
    , "description: Cool things"
    , "ai_assistance: |"
    , "  <p>This post used <a href=\"https://claude.ai\">AI</a>.</p>"
    , "---"
    , ""
    , "I like [this city](https://example.com/city)."
    , ""
    , "<p class=\"image__article\"><img src=\"/images/houses.jpeg\" alt=\"Houses\"></p>"
    , ""
    , "```"
    , "let x = 1"
    , "```"
    ]

rewrapped, reworded :: T.Text
rewrapped = T.replace "I like [this city]" "I like\n  [this city]" original <> "\n\n"
reworded  = T.replace "I like" "I love" original

goodTranslation :: Translation
goodTranslation = Translation
    Translated
        { translatedTitle       = "Montréal: notas"
        , translatedDescription = Just "Cosas chéveres"
        , translatedAiUse       = Just "<p>Este post usó <a href=\"https://claude.ai\">IA</a>.</p>"
        }
    (T.unlines
        [ "Me gusta [esta ciudad](https://example.com/city)."
        , ""
        , "<p class=\"image__article\"><img src=\"/images/houses.jpeg\" alt=\"Casas\"></p>"
        , ""
        , "```"
        , "let x = 1"
        , "```" ])

withBody :: (T.Text -> T.Text) -> Translation -> Translation
withBody change translation = translation { translationBody = change (translationBody translation) }

checks :: [(String, Translation, Bool)]
checks =
    [ ( "a translation that keeps the addresses and the code passes"
      , goodTranslation, False )
    , ( "a translation that changes an address is refused"
      , withBody (T.replace "example.com/city" "example.com/ciudad") goodTranslation, True )
    , ( "a translation that drops an image is refused"
      , withBody (T.replace "<img src=\"/images/houses.jpeg\" alt=\"Casas\">" "") goodTranslation, True )
    , ( "a translation that adds a link is refused"
      , withBody (<> "\n[más](https://example.com/more)\n") goodTranslation, True )
    , ( "a translation that changes code is refused"
      , withBody (T.replace "let x = 1" "sea x = 1") goodTranslation, True )
    , ( "a translation that loses the link of the explanation of the use of AI is refused"
      , goodTranslation { translationFields = (translationFields goodTranslation)
                            { translatedAiUse = Just "<p>Este post usó IA.</p>" } }, True )
    , ( "a translation without the description of its original is refused"
      , goodTranslation { translationFields = (translationFields goodTranslation)
                            { translatedDescription = Nothing } }, True )
    ]

--------------------------------------------------------------------------------
-- Readiness

accepted :: Either String T.Text
accepted = withFingerprint (Fingerprint "abc") "---\ntitle: Hola\n---\n\nCuerpo\n"

expectedAccepted, expectedAcceptedAgain :: T.Text
expectedAccepted      = "---\ntitle: Hola\nsource_fingerprint: abc\n---\n\nCuerpo\n"
expectedAcceptedAgain = "---\ntitle: Hola\nsource_fingerprint: new\n---\n\nCuerpo\n"

frontOf :: T.Text -> Metadata
frontOf text = either (const KeyMap.empty) fst (parsePage (T.unpack text))

acceptedFor :: T.Text -> Maybe Metadata
acceptedFor text = frontOf <$> either (const Nothing) Just
    (withFingerprint (fingerprint text) (renderTranslation goodTranslation))

readinesses :: [(String, T.Text, Maybe Metadata, Readiness)]
readinesses =
    [ ("an original without a translation is untranslated", original, Nothing, Untranslated)
    , ("a translation without a fingerprint is not accepted",
       original, Just (frontOf (renderTranslation goodTranslation)), Unaccepted)
    , ("a translation accepted for the original as it is is ready",
       original, acceptedFor original, Ready)
    , ("an original wrapped again after the acceptance is still ready",
       rewrapped, acceptedFor original, Ready)
    , ("an original reworded after the acceptance is out of date",
       reworded, acceptedFor original, Outdated)
    ]

expectedCommands :: [String]
expectedCommands =
    [ "stack exec site -- translate drafts/x.md"
    , "stack exec site -- translate --accept drafts/x.md"
    , "drafts/translations/x.md" ]

--------------------------------------------------------------------------------
-- The front matter of a translation

originalFront :: Metadata
originalFront = frontOf original

-- An original with a title alone.
bareFront :: Metadata
bareFront = frontOf "---\ntitle: Bare\nchannel: personal\n---\n\nText\n"

fieldCases :: [(String, Metadata, Metadata, Either () ())]
fieldCases =
    [ ("a translation with the words of its original is read",
       originalFront, frontOf (renderTranslation goodTranslation), Right ())
    , ("a translation with a fingerprint is read",
       originalFront,
       frontOf (either (const "") id (withFingerprint (Fingerprint "f") (renderTranslation goodTranslation))),
       Right ())
    , ("a translation with a key that its page takes from the original is refused",
       originalFront, frontOf "---\ntitle: T\ndescription: D\nai_assistance: A\ntags: life\n---\n", Left ())
    , ("a translation without a title is refused",
       originalFront, frontOf "---\ndescription: D\nai_assistance: A\n---\n", Left ())
    , ("a translation with a description that its original has not is refused",
       bareFront, frontOf "---\ntitle: T\ndescription: D\n---\n", Left ())
    , ("a translation of an original with a title alone has a title alone",
       bareFront, frontOf "---\ntitle: T\n---\n", Right ())
    ]

--------------------------------------------------------------------------------
-- The request and the answer

asked :: Value
asked = request "Rule: keep names." [("posts/2022-01-01-libros-2021.md", "Chévere.")]
                "posts/2026-07-31-montreal.md" original

requestIsExpected :: Bool
requestIsExpected = case asked of
    Object fields ->
        KeyMap.lookup "model" fields == Just (String "claude-fable-5-2")
        && maybe False (isInfixOf "\"required\":[\"title\",\"description\",\"ai_assistance\",\"body\"]"
                        . encoded) (KeyMap.lookup "output_config" fields)
    _ -> False

requestHasInputs :: Bool
requestHasInputs = all (`isInfixOf` encoded asked) ["Rule: keep names.", "Chévere.", "I like [this city]"]

encoded :: Value -> String
encoded = T.unpack . T.decodeUtf8 . LBS.toStrict . encode

answerWith :: String -> [Value] -> Value -> LBS.ByteString
answerWith reason content details = encode $ object
    [ "type" .= ("message" :: String), "stop_reason" .= reason
    , "content" .= content, "stop_details" .= details ]

translationJson :: T.Text
translationJson = T.pack . encoded $ object
    [ "title" .= ("T" :: String), "description" .= Null, "ai_assistance" .= Null
    , "body" .= ("Hola." :: String) ]

answers :: [(String, LBS.ByteString, Either () T.Text)]
answers =
    [ ( "a finished answer gives its translation, after its thinking"
      , answerWith "end_turn"
            [ object [ "type" .= ("thinking" :: String), "thinking" .= ("" :: String) ]
            , object [ "type" .= ("text" :: String), "text" .= translationJson ] ] Null
      , Right "Hola." )
    , ( "an answer cut at the limit of tokens gives no translation"
      , answerWith "max_tokens" [] Null, Left () )
    , ( "a refusal gives no translation"
      , answerWith "refusal" [] (object [ "type" .= ("refusal" :: String), "category" .= ("cyber" :: String) ])
      , Left () )
    , ( "an answer that is not the schema gives no translation"
      , answerWith "end_turn" [ object [ "type" .= ("text" :: String), "text" .= ("{}" :: String) ] ] Null
      , Left () )
    ]
