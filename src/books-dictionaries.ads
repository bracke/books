with Ada.Containers.Indefinite_Vectors;
private with Ada.Containers.Vectors;
private with Ada.Strings.Unbounded;

--  Local dictionaries in the StarDict format (an .ifo description, an .idx
--  word list and a .dict or dictzip .dict.dz body), as KOReader and
--  GoldenDict read them. Books ships none: the reader puts their own in a
--  folder. A dictionary's word list stays on disk: its first lookup reads it
--  through once, keeping every Step'th word and where it is, and each lookup
--  then reads only the few entries between two of those. A compressed word
--  list (.idx.gz) is kept inflated instead.
package Books.Dictionaries is
   --  At most this many dictionaries are used, compressed word lists of at
   --  most Max_Index bytes inflated, Max_Loaded bytes kept for them all,
   --  words of at most Max_Word bytes, entries of at most Max_Entry bytes,
   --  and a lookup's text is cut at Max_Text bytes.
   Max_Dictionaries : constant := 256;
   Max_Index : constant := 64 * 1_048_576;
   Max_Word : constant := 4_096;
   Step : constant := 32;
   Default_Loaded : constant := 512 * 1_048_576;
   --  A variable so the tests can lower it; set before any lookup.
   Max_Loaded : Long_Long_Integer := Default_Loaded;
   Max_Entry : constant := 262_144;
   Max_Text : constant := 262_144;
   --  A gzip body without chunks is inflated from its start up to an entry
   --  wanted, keeping this much from that entry on for the others of the
   --  same lookup, which lie mostly near it.
   Window_Size : constant := 1_048_576;
   --  The times such a body was inflated, for the tests.
   Gzip_Passes : Natural := 0;

   package Folder_Lists is new Ada.Containers.Indefinite_Vectors (Positive, String);

   --  Where dictionaries are looked for: Books' own folder (Folder), then
   --  StarDict's usual ones.
   function Folder return String;
   function Default_Folders return Folder_Lists.Vector;

   type Shelf is limited private;

   --  Find the dictionaries in Folders and in their subfolders, forgetting
   --  those found before.
   procedure Scan (Into : in out Shelf; Folders : Folder_Lists.Vector);
   function Count (On : Shelf) return Natural;
   function Name (On : Shelf; Index : Positive) return String;
   --  The bytes kept for dictionary Index; 0 before its first lookup.
   function Held (On : Shelf; Index : Positive) return Natural;

   --  What Folders hold now, as far as finding dictionaries goes: each
   --  dictionary file in them and their subfolders (.ifo, word list,
   --  synonyms, body), with its size and when it last changed. A shelf scanned when this was different is out of date.
   function Signature (Folders : Folder_Lists.Vector) return String;

   --  The entries for Word in every dictionary, each headed by its
   --  dictionary's name, as plain text with line breaks; "" for none. A word
   --  not found as given is tried with its first letter, then all of it, in
   --  lower case. A word found only in a dictionary's synonyms (its .syn
   --  file) gives the entries it stands for, each headed by their word.
   function Look_Up (On : in out Shelf; Word : String) return String;

   --  The word or phrase in a selection, without the spaces, punctuation
   --  and quotation marks around it, and cut at 100 bytes; "" for none.
   function Word_Of (Selection : String) return String;

   --  HTML, XDXF or Pango markup as plain text: tags dropped, line breaks
   --  kept, entities decoded, runs of spaces made one.
   function Plain_Text (Markup : String) return String;

   --  StarDict's word order: ASCII letters compared without case first,
   --  then bytes.
   function Compare (Left, Right : String) return Integer;
private
   package Natural_Vectors is new Ada.Containers.Vectors (Positive, Natural);
   --  A word list (.idx) or a synonym list (.syn): entries of a word, a
   --  zero byte and Tail bytes. Samples gives where entries 1, 1 + Step,
   --  1 + 2 * Step ... start (counted from 0), Sample_Words their words.
   type Word_List is record
      Path : Ada.Strings.Unbounded.Unbounded_String;
      Tail : Positive := 8;
      --  Inflated from gzip into Data, rather than read from the file.
      Packed : Boolean := False;
      Data : Ada.Strings.Unbounded.Unbounded_String;
      Size, Count : Natural := 0;
      Samples : Natural_Vectors.Vector;
      Sample_Words : Folder_Lists.Vector;
   end record;
   type Dictionary is record
      Name, Body_Path, Types : Ada.Strings.Unbounded.Unbounded_String;
      Wide_Offsets : Boolean := False;
      Loaded, Broken, Compressed : Boolean := False;
      Words, Synonyms : Word_List;
      --  A dictzip body: its chunks' length uncompressed, and where each
      --  chunk starts in the file, with the end after the last; a gzip body
      --  without chunks is inflated from its start, and Window_Size bytes
      --  of it kept from Window_From during a lookup.
      Chunk_Length : Natural := 0;
      Chunks : Natural_Vectors.Vector;
      Window_From : Natural := 0;
      Window : Ada.Strings.Unbounded.Unbounded_String;
      Held : Natural := 0;
   end record;
   package Dictionary_Vectors is new Ada.Containers.Vectors (Positive, Dictionary);
   type Shelf is limited record
      Items : Dictionary_Vectors.Vector;
      Loaded : Natural := 0;
   end record;
end Books.Dictionaries;
