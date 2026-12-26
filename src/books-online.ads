with Ada.Strings.Unbounded;

--  Looking a word up on the web, only when the reader asks: Wiktionary's
--  definitions (in English, for words of any language), and else the
--  opening of the Wikipedia article in the book's language.
package Books.Online is
   type Outcome is (Found, Missing, Failed);
   type Site is (Wiktionary, Wikipedia);

   --  A language tag's primary subtag in lower case, "en" for none.
   function Language_Of (Tag : String) return String;

   --  Word as a page title in a URL: spaces as underscores, every byte
   --  outside letters, digits and - . _ ~ percent-encoded.
   function Title (Word : String) return String;
   function Wiktionary_Address (Word : String) return String;
   function Wikipedia_Address (Word, Language : String) return String;

   --  The definitions in a Wiktionary answer, those of Language first (else
   --  English, else the first language there), at most eight, as plain
   --  text; "" for none.
   function Definitions (JSON, Language : String) return String;
   --  The plain text of a Wikipedia summary answer; "" for none, or for a
   --  disambiguation page.
   function Summary (JSON : String) return String;

   --  Ask Wiktionary, then Wikipedia when Wiktionary has no entry. Text is
   --  the answer, From the site it came from. Gives up after a few seconds.
   procedure Look_Up (Word, Language : String; Text : out Ada.Strings.Unbounded.Unbounded_String;
                      From : out Site; Result : out Outcome);

   --  Fetch one address, as Look_Up does: Body_Text is set only when the
   --  answer is a 200; Missing for a 404, Failed otherwise. Overridable
   --  for tests through Fetcher.
   type Fetch_Access is access procedure (Address : String; Body_Text : out Ada.Strings.Unbounded.Unbounded_String;
                                          Result : out Outcome);
   procedure Fetch (Address : String; Body_Text : out Ada.Strings.Unbounded.Unbounded_String; Result : out Outcome);
   Fetcher : Fetch_Access := Fetch'Access;
end Books.Online;
