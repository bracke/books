with Ada.Containers.Vectors;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Books.Files;

--  The words looked up while reading, kept for review: each with the
--  sentence it was found in, its book and where it is there, as
--  vocabulary.json in the state folder, for every book. A word looked up
--  again moves to the end of the list with its newest sentence, counted
--  once more. Several Books may share the folder: each takes in what the
--  others saved before writing (Merge).
package Books.Vocabulary is
   --  The most words kept: past it, the oldest go.
   Most_Words : constant := 2_000;
   --  The most of a word and of its sentence kept, in bytes.
   Most_Word : constant := 128;
   Most_Context : constant := 600;

   type Word_Entry is record
      ID : Unbounded_String;
      Word, Language : Unbounded_String;
      --  The sentence it was looked up in.
      Context : Unbounded_String;
      --  The book's title and file, and the place as a CFI of the book
      --  (CFI.Point), to open it there again.
      Book, Path, Spot : Unbounded_String;
      --  When last looked up, as Reader.Timestamp keeps time (UTC).
      Added : Unbounded_String;
      Looks : Positive := 1;
   end record;
   package Entries is new Ada.Containers.Vectors (Positive, Word_Entry);

   type Log is record
      --  Oldest first.
      Words : Entries.Vector;
      Dirty : Boolean := False;
      --  The file as last read or written, the base of a merge.
      Kept : Unbounded_String;
   end record;

   --  Word, looked up in Language in Context, noted: a new entry, or the one
   --  of the same word and language (case aside) moved to the end and
   --  counted again. Now is the time, Reader.Timestamp's form ("" for the
   --  clock's). Nothing for a word of no letters.
   procedure Add (L : in out Log; Word, Language, Context, Book, Path, Spot : String; Now : String := "");
   --  The entry ID removed, if it is there.
   procedure Remove (L : in out Log; ID : String);
   --  The index of entry ID, 0 where it is not there.
   function Find (L : Log; ID : String) return Natural;

   --  The sentence of Text (a chapter's Visible) around bytes [First,
   --  Limit), at most Most_Context bytes of it about the word.
   function Context_Of (Text : String; First, Limit : Natural) return String;

   function Encode (L : Log) return String;
   --  False, with L empty, for data that is not a vocabulary file of schema 1.
   function Decode (Data : String; L : out Log) return Boolean;
   --  Read vocabulary.json, or its .bak where it is damaged; an empty list
   --  where there is none. False where neither can be read.
   function Load (Store : Files.Owner; L : out Log) return Boolean;
   --  Write L where it changed, under the state folder's lock, the file before
   --  it kept as .bak; what another Books saved since this one read or wrote
   --  the file taken in first.
   function Save (Store : Files.Owner; L : in out Log) return Boolean;
   --  Theirs with what Mine changed since Base: its new words and new looks
   --  added, the words it removed gone.
   function Merge (Base, Mine, Theirs : Log) return Log;

   --  Files to study the words with, by a path's extension: tab-separated
   --  for Anki (.tsv, .txt: the word, its sentence with the word in bold,
   --  the book), CSV (.csv) and Markdown (.md, and any other).
   type Format is (Anki, CSV, Markdown);
   function Format_Of (Path : String) return Format;
   function Export_Text (L : Log; Kind : Format) return String;
   --  The list written to Path, never over an existing file unless Replace.
   function Export (L : Log; Path : String; Replace : Boolean := False) return Boolean;
end Books.Vocabulary;
