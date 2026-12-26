with Ada.Containers.Indefinite_Vectors;
private with Ada.Containers.Vectors;
private with Ada.Strings.Unbounded;

--  Local dictionaries in the StarDict format (an .ifo description, an .idx
--  word list and a .dict or dictzip .dict.dz body), as KOReader and
--  GoldenDict read them. Books ships none: the reader puts their own in a
--  folder. A dictionary's word list is read on its first lookup and kept.
package Books.Dictionaries is
   --  At most this many dictionaries are used, word lists of at most
   --  Max_Index bytes, entries of at most Max_Entry bytes, and a lookup's
   --  text is cut at Max_Text bytes.
   Max_Dictionaries : constant := 32;
   Max_Index : constant := 64 * 1_048_576;
   Max_Entry : constant := 262_144;
   Max_Text : constant := 16_384;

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

   --  The entries for Word in every dictionary, each headed by its
   --  dictionary's name, as plain text with line breaks; "" for none. A word
   --  not found as given is tried with its first letter, then all of it, in
   --  lower case.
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
   type Dictionary is record
      Name, Index_Path, Body_Path, Types : Ada.Strings.Unbounded.Unbounded_String;
      Wide_Offsets : Boolean := False;
      Loaded, Broken, Compressed : Boolean := False;
      Index : Ada.Strings.Unbounded.Unbounded_String;
      Starts : Natural_Vectors.Vector;
      --  A dictzip body: its chunks' length uncompressed, and where each
      --  chunk starts in the file, with the end after the last; a gzip body
      --  without chunks is inflated whole into Whole.
      Chunk_Length : Natural := 0;
      Chunks : Natural_Vectors.Vector;
      Whole : Ada.Strings.Unbounded.Unbounded_String;
   end record;
   package Dictionary_Vectors is new Ada.Containers.Vectors (Positive, Dictionary);
   type Shelf is limited record
      Items : Dictionary_Vectors.Vector;
   end record;
end Books.Dictionaries;
