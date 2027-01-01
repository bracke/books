with Books.Printing;
with Books.Reader;
with Books.Rendering;
with Imagelib;
private with Books.Types;
private with Guikit.Vulkan;
private with Textrender;

--  The pages of a print job, drawn one at a time. A job lays out a second
--  copy of the book open in a tab, at the paper's size and Print_DPI, in
--  the tab's reading settings but light colours, and draws each page as
--  the window draws a page in focus mode, into a renderer of its own
--  without a window, from which the pixels are read back; where no such
--  renderer can be made, or making one would end the process (MoltenVK on
--  some Intel Macs), the same frame is painted on the CPU
--  (Guikit.Vulkan.Software). The tab is only read, and goes on as it was.
package Books.Print_Jobs is
   type Outcome is (Ready, No_Renderer, Not_Laid_Out);

   --  How the pages are drawn: by the GPU where it can, else the CPU
   --  (Automatic); or by either alone.
   type Painter is (Automatic, GPU_Only, CPU_Only);

   type Job is limited private;

   --  Start a job for Choice of Source's book.
   --  @param Item The job; open only when Result is Ready.
   --  @param Source The tab printed: its book, language, reading settings and place.
   --  @param Look The window's view, whose reading settings the pages keep.
   --  @param Choice What is printed, and on what paper.
   --  @param Result Ready; No_Renderer where the pages are to be drawn by
   --  the GPU alone and no renderer without a window can be made, or making
   --  one would end the process, or where the fonts cannot be read;
   --  Not_Laid_Out where the book does not open again.
   --  @param Using Who draws the pages.
   procedure Open
     (Item : in out Job; Source : Reader.Session; Look : Rendering.View; Choice : Printing.Options;
      Result : out Outcome; Using : Painter := Automatic);

   --  Whether a renderer without a window can be made here, as Open makes
   --  one: False on a machine with no Vulkan device, or where making one
   --  would end the process (Books.Renderer_Probe). Pages are drawn on the
   --  CPU then.
   function Renderer_Available return Boolean;

   --  Whether an open job's pages are painted on the CPU.
   function On_CPU (Item : Job) return Boolean;

   --  Draw the next page.
   --  @param Item An open job.
   --  @param Picture Receives the page, four bytes a pixel (red, green,
   --  blue, alpha), top row first.
   --  @return False when no page is left, or it could not be drawn.
   function Next (Item : in out Job; Picture : out Imagelib.Image) return Boolean;

   --  How many pages were drawn.
   --  @param Item The job.
   --  @return The count.
   function Drawn (Item : Job) return Natural;

   --  Whether a page is left to draw.
   --  @param Item The job.
   --  @return True while the job is open and not at its end.
   function More (Item : Job) return Boolean;

   --  Whether the last page was reached, rather than drawing failing.
   --  @param Item The job.
   --  @return True once every page was drawn.
   function Complete (Item : Job) return Boolean;

   --  End a job and free its book and renderer.
   --  @param Item The job; closed afterwards.
   procedure Close (Item : in out Job);
private
   type Book_Access is access Reader.Session;

   type Job is limited record
      Open, Finished, Complete : Boolean := False;
      Book : Book_Access;
      Font : Textrender.Renderer;
      Device : Guikit.Vulkan.Vulkan_Renderer;
      Live_Device : Boolean := False;
      --  Pages painted on the CPU, not drawn by a device.
      Software : Boolean := False;
      Batch : Guikit.Vulkan.Submission_Batch;
      View : Rendering.View;
      Choice : Printing.Options;
      Chapter : Types.Occurrence_ID := 1;
      Count : Natural := 0;
      --  Whether the renderer reads back blue, green, red rather than red,
      --  green, blue.
      Swapped : Boolean := False;
   end record;
end Books.Print_Jobs;
