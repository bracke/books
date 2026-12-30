with Ada.Strings.Unbounded;
with Hostkit;
with Hostkit.Host;
with Hostkit.Printing;
with Imagelib;

--  Printing a book: its pages, laid out at the paper's size, go to the
--  printer as pictures (Books.Print_Jobs draws them). On Linux and macOS
--  each picture is written as a PNG file to a private temporary folder and
--  the files are handed to CUPS's lp, which fits them to the paper; on
--  Windows each goes to the printer through Hostkit.Printing. Arguments
--  reach lp as a vector, never through a shell, and the folder is deleted
--  once the job is handed over or given up. The book itself is only read.
package Books.Printing is
   --  Resolution a page is drawn at for the printer: the largest that keeps
   --  an A3 page within what Guikit reads back of one frame.
   Print_DPI : constant := 200;
   --  Most copies of one job, and most pages of one.
   Most_Copies : constant := 99;
   Most_Pages : constant := 2_000;
   --  Most bytes read from lp or lpstat, and seconds either may take
   --  before it is stopped.
   Most_Output : constant := 65_536;
   Most_Seconds : constant := 60.0;
   --  The program jobs are handed to, and the one that lists printers.
   --  The tests and the smoke run replace them.
   Spooler : Ada.Strings.Unbounded.Unbounded_String := Ada.Strings.Unbounded.To_Unbounded_String ("lp");
   Lister : Ada.Strings.Unbounded.Unbounded_String := Ada.Strings.Unbounded.To_Unbounded_String ("lpstat");

   --  What is printed: the whole book, the chapter shown, or the page shown.
   type Extent is (Whole_Book, This_Chapter, This_Page);

   --  What the reader chose in the print panel.
   --  @field Printer The printer's name; empty for the system's default.
   --  @field Pages What is printed.
   --  @field Copies How many copies.
   --  @field Two_Sided Print on both sides, turning on the long edge.
   --  @field Paper The paper; Printer_Paper keeps the printer's own, laid
   --  out as A4.
   --  @field Orientation Portrait or landscape; Printer_Orientation is
   --  portrait.
   type Options is record
      Printer : Ada.Strings.Unbounded.Unbounded_String;
      Pages : Extent := This_Chapter;
      Copies : Positive range 1 .. Most_Copies := 1;
      Two_Sided : Boolean := False;
      Paper : Hostkit.Printing.Paper_Size := Hostkit.Printing.Printer_Paper;
      Orientation : Hostkit.Printing.Paper_Orientation := Hostkit.Printing.Printer_Orientation;
   end record;

   --  The size of a printed page in pixels at Print_DPI.
   --  @param Job The options, whose paper and orientation decide it.
   --  @param Width Receives the width.
   --  @param Height Receives the height.
   procedure Page_Pixels (Job : Options; Width, Height : out Positive);

   --  CUPS's name of a paper.
   --  @param Paper The paper.
   --  @return The media name; empty for the printer's own.
   function Media_Name (Paper : Hostkit.Printing.Paper_Size) return String;

   --  The printers lpstat -e lists, one name a line.
   --  @param Output What lpstat printed.
   --  @return The names, without blank lines or duplicates.
   function Destinations (Output : String) return Hostkit.String_Vectors.Vector;

   --  The default printer lpstat -d names in the C locale.
   --  @param Output What lpstat printed.
   --  @return The name after "system default destination: ", or empty.
   function Default_Of (Output : String) return String;

   --  The printers of this system and its default.
   --  @param Names Receives the printers.
   --  @param Default Receives the default printer, or empty.
   procedure Find_Printers
     (Names : out Hostkit.String_Vectors.Vector; Default : out Ada.Strings.Unbounded.Unbounded_String);

   --  lp's arguments for a job of page pictures.
   --  @param Job The options.
   --  @param Title The job's name in the queue.
   --  @param Files The pictures, in order.
   --  @return The arguments, without the program.
   function Arguments
     (Job : Options; Title : String; Files : Hostkit.String_Vectors.Vector) return Hostkit.String_Vectors.Vector;

   --  How the Windows spooler is told the job.
   --  @param Job The options.
   --  @return The settings.
   function Settings_Of (Job : Options) return Hostkit.Printing.Job_Settings;

   --  Run a program in the C locale, read what it prints, and wait for it,
   --  stopping it after Most_Seconds.
   --  @param Program Program to start: a path, or a name found on PATH.
   --  @param Arguments Its arguments.
   --  @param Output Receives at most Most_Output bytes of its output.
   --  @return Whether it started and exited with status 0.
   function Run
     (Program : String; Arguments : Hostkit.String_Vectors.Vector;
      Output : out Ada.Strings.Unbounded.Unbounded_String) return Boolean;

   --  A job being handed its pages.
   type Spool is limited private;

   --  Start a job: on Windows with the spooler, elsewhere with a private
   --  folder for the pictures.
   --  @param Item The job.
   --  @param Job The options.
   --  @param Title The job's name in the queue.
   --  @param Host The system, which decides how pages travel.
   --  @return False when it could not be started.
   function Start
     (Item : in out Spool; Job : Options; Title : String; Host : Hostkit.Host.Kind := Hostkit.Host.Current)
      return Boolean;

   --  One page: to the Windows spooler, or as a PNG file for lp.
   --  @param Item A started job.
   --  @param Picture The page, four bytes a pixel (red, green, blue, alpha).
   --  @return False when it could not be taken.
   function Put (Item : in out Spool; Picture : Imagelib.Image) return Boolean;

   --  How many pages the job holds.
   --  @param Item The job.
   --  @return The count.
   function Pages (Item : Spool) return Natural;

   --  Hand the job over: end it on Windows, run lp with its pictures
   --  elsewhere; the pictures are deleted either way.
   --  @param Item The job; closed afterwards.
   --  @return True when the printer's queue took it.
   function Finish (Item : in out Spool) return Boolean;

   --  Give a job up, deleting what it wrote.
   --  @param Item The job; closed afterwards.
   procedure Cancel (Item : in out Spool);
private
   type Spool is limited record
      Open : Boolean := False;
      Host : Hostkit.Host.Kind := Hostkit.Host.Unsupported;
      Job : Options;
      Title : Ada.Strings.Unbounded.Unbounded_String;
      Folder : Ada.Strings.Unbounded.Unbounded_String;
      Files : Hostkit.String_Vectors.Vector;
      Count : Natural := 0;
      Windows_Job : Hostkit.Printing.Job;
   end record;
end Books.Printing;
