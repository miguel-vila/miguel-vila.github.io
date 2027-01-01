{-# LANGUAGE OverloadedStrings #-}
-- What a delivery to a newsletter decides, and how it reads a feed. The
-- requests to Buttondown are not tested here.
module Main (main) where

import           Control.Monad (forM, unless)
import qualified Data.ByteString.Lazy.Char8 as LBSC
import           Data.Time.Calendar (fromGregorian)
import           Data.Time.Clock (UTCTime(..), addUTCTime, nominalDay)
import           System.Exit (exitFailure)

import           Newsletter

main :: IO ()
main = do
    results <- forM cases $ \(name, passed) -> do
        putStrLn ((if passed then "ok    " else "FAILED ") ++ name)
        return passed
    unless (and results) exitFailure

cases :: [(String, Bool)]
cases =
    [ (name, steps now (Feed site posts) emails == expectedSteps)
    | (name, posts, emails, expectedSteps) <- deliveries ]
    ++
    [ ("a feed gives its site and its posts", parseFeed feedOfOnePost == Right expectedFeed)
    , ("a feed with an item that has no date is refused",
       parseFeed (withoutDate feedOfOnePost) == Left expectedRefusal)
    ]

site :: String
site = "https://invariante.co"

now :: UTCTime
now = UTCTime (fromGregorian 2027 1 10) 0

-- A post that is news at `now`, and one that is not.
newPost, oldPost :: Post
newPost = Post (site ++ "/posts/new.html") (addUTCTime (-2 * nominalDay) now)
               (Letter "New" "About the new one" "<p>new</p>")
oldPost = Post (site ++ "/posts/old.html") (addUTCTime (-30 * nominalDay) now)
               (Letter "Old" "About the old one" "<p>old</p>")

emailOf :: Post -> EmailState -> Email
emailOf post state = Email "em_1" (Just (postAddress post)) state (postLetter post)

reworded :: Post -> Post
reworded post = post { postLetter = (postLetter post) { letterBody = "<p>reworded</p>" } }

deliveries :: [(String, [Post], [Email], [Step])]
deliveries =
    [ ( "a new post without an email is sent after the time to correct it"
      , [newPost], []
      , [Send newPost (addUTCTime 3600 now)] )
    , ( "an old post without an email goes into the archive"
      , [oldPost], []
      , [Archive oldPost] )
    , ( "a post whose email waits and says the same needs nothing"
      , [newPost], [emailOf newPost Scheduled]
      , [] )
    , ( "a post that changed while its email waits revises the email"
      , [reworded newPost], [emailOf newPost Scheduled]
      , [Revise (emailOf newPost Scheduled) (reworded newPost)] )
    , ( "a post that changed after its email was sent needs nothing"
      , [reworded newPost], [emailOf newPost Settled]
      , [] )
    , ( "an entry of the archive with the date of its post needs nothing"
      , [oldPost], [emailOf oldPost (Archived (Just (postDate oldPost)))]
      , [] )
    , ( "an entry of the archive without a date gets the date of its post"
      , [oldPost], [emailOf oldPost (Archived Nothing)]
      , [Date (emailOf oldPost (Archived Nothing)) oldPost] )
    , ( "an email that waits for a post that left the feed is withdrawn"
      , [], [emailOf newPost Scheduled]
      , [Withdraw (emailOf newPost Scheduled)] )
    , ( "an email that was sent for a post that left the feed stays"
      , [], [emailOf newPost Settled]
      , [] )
    , ( "an email that waits and is not a copy of a page of the site stays"
      , [], [writtenAtButtondown, copyOfAnotherSite]
      , [] )
    ]
  where
    writtenAtButtondown = Email "em_2" Nothing Scheduled (Letter "A note" "" "<p>note</p>")
    copyOfAnotherSite   = Email "em_3" (Just "https://example.com/posts/new.html") Scheduled
                                (Letter "Elsewhere" "" "<p>elsewhere</p>")

feedOfOnePost :: LBSC.ByteString
feedOfOnePost = LBSC.pack $ unlines
    [ "<?xml version=\"1.0\" encoding=\"utf-8\"?>"
    , "<rss version=\"2.0\" xmlns:content=\"http://purl.org/rss/1.0/modules/content/\">"
    , "<channel>"
    , "  <title>The site</title>"
    , "  <link>https://invariante.co</link>"
    , "  <item>"
    , "    <title>Streams &amp; &quot;sinks&quot;</title>"
    , "    <link>https://invariante.co/posts/streams.html</link>"
    , "    <description><![CDATA[About <streams>]]></description>"
    , "    <content:encoded><![CDATA[<p>a ]]]]><![CDATA[> b &amp; c</p>]]></content:encoded>"
    , "    <pubDate>Sat, 06 Mar 2021 00:00:00 UT</pubDate>"
    , "  </item>"
    , "</channel>"
    , "</rss>"
    ]

expectedFeed :: Feed
expectedFeed = Feed "https://invariante.co"
    [ Post "https://invariante.co/posts/streams.html" (UTCTime (fromGregorian 2021 3 6) 0)
           (Letter "Streams & \"sinks\"" "About <streams>" "<p>a ]]> b &amp; c</p>") ]

withoutDate :: LBSC.ByteString -> LBSC.ByteString
withoutDate = LBSC.unlines . filter (not . LBSC.isPrefixOf "    <pubDate>") . LBSC.lines

expectedRefusal :: String
expectedRefusal = "the item of https://invariante.co/posts/streams.html has 0 <pubDate>, and must have one"
