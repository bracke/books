with Ada.Containers;
with Ada.Streams;
with Ada.Strings.Unbounded;
with Ada.Unchecked_Deallocation;
with Books.Errors;
with Books.Locations;
with Books.Renderer_Probe;
with Books.Settings;
with Guikit.Draw;
with Guikit.Shared_Bytes;
with Guikit.Vulkan.Software;
with Interfaces;

package body Books.Print_Jobs is
   use type Books.Errors.Code;
   use type Books.Types.Occurrence_ID;
   use type Guikit.Vulkan.Vulkan_Status;
   use type Interfaces.Unsigned_32;
   use type Ada.Streams.Stream_Element_Offset;
   use type Printing.Extent;

   procedure Free is new Ada.Unchecked_Deallocation (Reader.Session, Book_Access);

   --  Learn the order the renderer reads its pixels back in, from a frame
   --  filled with pure red.
   function Learn_Order (Item : in out Job) return Boolean is
      W : constant Positive := Item.View.Width;
      H : constant Positive := Item.View.Height;
      procedure Fill (Data : out Guikit.Shared_Bytes.Byte_Buffer) is
      begin
         for I in Data'Range loop
            Data (I) := (if (I - Data'First) mod 4 in 0 | 3 then 255 else 0);
         end loop;
      end Fill;
      Images : Guikit.Draw.Image_Quad_Vectors.Vector;
      Nothing : Guikit.Draw.Text_Render_Result;
      Batch : Guikit.Vulkan.Submission_Batch;
      Red : Interfaces.Unsigned_32;
   begin
      Images.Append (Guikit.Draw.Image_Quad'(Pixels => Guikit.Shared_Bytes.Create (16, Fill'Access),
                                             Width => 2, Height => 2,
                      Destination => (0, 0, W, H), Clip => (0, 0, W, H)));
      Batch := Guikit.Vulkan.Build_Submission
        (Guikit.Draw.Rectangle_Command_Vectors.Empty_Vector, Guikit.Draw.Triangle_Command_Vectors.Empty_Vector,
         Guikit.Draw.Icon_Command_Vectors.Empty_Vector, Guikit.Draw.Rectangle_Command_Vectors.Empty_Vector,
         (Width => W, Height => H, Main_Width => W, Main_Height => H, others => <>),
         Guikit.Draw.Theme_Light, Nothing, Images);
      if Guikit.Vulkan.Present_Frame (Item.Device, Batch, W, H) /= Guikit.Vulkan.Vulkan_Presented then
         return False;
      end if;
      Guikit.Vulkan.Settle_Readback (Item.Device);
      Red := Guikit.Vulkan.Readback_Pixel (Item.Device, W / 2, H / 2);
      Item.Swapped := Red / 16#100# mod 16#100# = 16#FF# and then Red / 16#1_000_000# = 0;
      return Red /= 0;
   end Learn_Order;

   function Renderer_Available return Boolean is
   begin
      if not Renderer_Probe.Safe then
         return False;
      end if;
      declare
         Device : Guikit.Vulkan.Vulkan_Renderer;
         Made : constant Boolean :=
           Guikit.Vulkan.Initialize_Headless (Device, 16, 16) = Guikit.Vulkan.Vulkan_Swapchain_Ready;
      begin
         Guikit.Vulkan.Shutdown (Device);
         return Made;
      end;
   end Renderer_Available;

   function On_CPU (Item : Job) return Boolean is (Item.Open and then Item.Software);

   procedure Open
     (Item : in out Job; Source : Reader.Session; Look : Rendering.View; Choice : Printing.Options;
      Result : out Outcome; Using : Painter := Automatic)
   is
      W, H : Positive;
   begin
      Close (Item);
      Result := No_Renderer;
      Printing.Page_Pixels (Choice, W, H);
      Item.Choice := Choice;
      Item.View := (others => <>);
      Item.View.Width := W;
      Item.View.Height := H;
      Item.View.Scale := Float (Printing.Print_DPI) / 96.0;
      Item.View.Preferences := Look.Preferences;
      Item.View.Preferences.Look := Settings.Light_Look;
      Item.View.Theme := Guikit.Draw.Theme_Light;
      Item.View.Focus_Mode := True;
      Item.View.Display := Rendering.Single;
      --  The widest margin, about two thirds of an inch, and the widest
      --  column, which the page's width bounds.
      Item.View.Margin := 140;
      Item.View.Column := 1_400;
      if not Rendering.Initialize (Item.Font) then
         return;
      end if;
      --  Where making the renderer would end the process, as MoltenVK does
      --  on some Macs, none is made: the pages are painted on the CPU, as
      --  where none can be made.
      Item.Software := Using = CPU_Only or else (Using = Automatic and then not Renderer_Probe.Safe);
      if not Item.Software then
         if not Renderer_Probe.Safe then
            return;
         end if;
         if Guikit.Vulkan.Initialize_Headless (Item.Device, W, H) = Guikit.Vulkan.Vulkan_Swapchain_Ready then
            Item.Live_Device := True;
            Guikit.Vulkan.Set_Readback_Enabled (Item.Device, True);
         else
            Guikit.Vulkan.Shutdown (Item.Device);
         end if;
         if not Item.Live_Device or else not Learn_Order (Item) then
            Close (Item);
            if Using = GPU_Only then
               return;
            end if;
            Item.Software := True;
         end if;
      end if;
      Result := Not_Laid_Out;
      Item.Book := new Reader.Session;
      Item.Book.Path := Source.Path;
      Item.Book.Language := Source.Language;
      Item.Book.Locked_Text := Source.Locked_Text;
      Item.Book.Options := Source.Options;
      Item.Book.Options.Width := Rendering.Width (Item.View);
      Item.Book.Options.Height := Rendering.Height (Item.View);
      Item.Book.Options.Scale := Item.View.Scale;
      Item.Book.Options.Area := Rendering.Area_Width (Item.View);
      Item.Book.Height := Rendering.Height (Item.View);
      Reader.Prepare (Item.Book.all, Ada.Strings.Unbounded.To_String (Source.Path), Item.Book.Options.Width,
                      Item.Book.Height, Item.Book.Options);
      Reader.Finish (Item.Book.all, Item.Font);
      if Item.Book.Status /= Books.Errors.OK then
         Close (Item);
         return;
      end if;
      case Choice.Pages is
         when Printing.Whole_Book => null;
         when Printing.This_Chapter =>
            Reader.Restore (Item.Book.all, Item.Font, Locations.Capture (Source.Doc, 0));
            Item.Book.Page := 1;
         when Printing.This_Page =>
            Reader.Restore (Item.Book.all, Item.Font, Locations.Capture (Source.Doc, Reader.Here (Source).Offset));
      end case;
      if Item.Book.Status /= Books.Errors.OK then
         Close (Item);
         return;
      end if;
      Item.Chapter := Item.Book.Doc.Occurrence;
      Item.Open := True;
      Result := Ready;
   end Open;

   --  The frame read back, as a picture of red, green, blue and alpha.
   procedure Read_Back (Item : Job; Picture : out Imagelib.Image) is
      W : constant Positive := Item.View.Width;
      H : constant Positive := Item.View.Height;
      --  The pixels on the heap, filled below and copied out.
      type Byte_Access is access Imagelib.Byte_Array;
      procedure Free is new Ada.Unchecked_Deallocation (Imagelib.Byte_Array, Byte_Access);
      Data : Byte_Access := new Imagelib.Byte_Array (0 .. Ada.Streams.Stream_Element_Offset (W * H * 4) - 1);
      Next : Ada.Streams.Stream_Element_Offset := 0;
      --  The page's own colour, in its corner, which the margin always
      --  shows: printed as white paper rather than a faint tint.
      Background : constant Interfaces.Unsigned_32 := Guikit.Vulkan.Readback_Pixel (Item.Device, 0, 0);
   begin
      for Y in 0 .. H - 1 loop
         for X in 0 .. W - 1 loop
            declare
               Read : constant Interfaces.Unsigned_32 := Guikit.Vulkan.Readback_Pixel (Item.Device, X, Y);
               Value : constant Interfaces.Unsigned_32 := (if Read = Background then 16#FFFF_FFFF# else Read);
               First : constant Ada.Streams.Stream_Element := Ada.Streams.Stream_Element (Value / 16#1_000_000#);
               Second : constant Ada.Streams.Stream_Element :=
                 Ada.Streams.Stream_Element (Value / 16#1_0000# mod 16#100#);
               Third : constant Ada.Streams.Stream_Element := Ada.Streams.Stream_Element (Value / 16#100# mod 16#100#);
            begin
               Data (Next) := (if Item.Swapped then Third else First);
               Data (Next + 1) := Second;
               Data (Next + 2) := (if Item.Swapped then First else Third);
               --  A page is opaque.
               Data (Next + 3) := 255;
               Next := Next + 4;
            end;
         end loop;
      end loop;
      Picture := (Width => W, Height => H, Pixels => <>);
      Picture.Pixels.Reserve_Capacity (Ada.Containers.Count_Type (W * H * 4));
      for B of Data.all loop
         Picture.Pixels.Append (B);
      end loop;
      Free (Data);
   end Read_Back;

   --  The frame painted on the CPU, as a picture: the page's own colour, in
   --  its corner, printed as white paper, as Read_Back prints it.
   procedure Paint (Item : Job; Picture : out Imagelib.Image) is
      use type Interfaces.Unsigned_8;
      W : constant Positive := Item.View.Width;
      H : constant Positive := Item.View.Height;
      type Buffer_Access is access Guikit.Vulkan.Software.Pixel_Buffer;
      procedure Free is new Ada.Unchecked_Deallocation (Guikit.Vulkan.Software.Pixel_Buffer, Buffer_Access);
      Data : Buffer_Access := new Guikit.Vulkan.Software.Pixel_Buffer (0 .. W * H * 4 - 1);
   begin
      Guikit.Vulkan.Software.Paint (Item.Batch, W, H, Data.all);
      Picture := (Width => W, Height => H, Pixels => <>);
      Picture.Pixels.Reserve_Capacity (Ada.Containers.Count_Type (W * H * 4));
      for I in 0 .. W * H - 1 loop
         if Data (4 * I) = Data (0) and then Data (4 * I + 1) = Data (1) and then Data (4 * I + 2) = Data (2) then
            for K in 1 .. 4 loop
               Picture.Pixels.Append (255);
            end loop;
         else
            for K in 0 .. 3 loop
               Picture.Pixels.Append (Ada.Streams.Stream_Element (Data (4 * I + K)));
            end loop;
         end if;
      end loop;
      Free (Data);
   exception
      when others =>
         Free (Data);
         raise;
   end Paint;

   function Next (Item : in out Job; Picture : out Imagelib.Image) return Boolean is
      W : constant Positive := Item.View.Width;
      H : constant Positive := Item.View.Height;
   begin
      Picture := (others => <>);
      if not Item.Open or else Item.Finished then
         return False;
      end if;
      Rendering.Draw (Item.Book, Item.View, Item.Font, Item.Batch);
      if Item.Software then
         Paint (Item, Picture);
      elsif Guikit.Vulkan.Present_Frame (Item.Device, Item.Batch, W, H) /= Guikit.Vulkan.Vulkan_Presented then
         Item.Finished := True;
         return False;
      else
         Guikit.Vulkan.Settle_Readback (Item.Device);
         Read_Back (Item, Picture);
      end if;
      Item.Count := Item.Count + 1;
      --  Then on to the next page, or the end.
      declare
         Before : constant Reader.Location := Reader.Here (Item.Book.all);
         use type Reader.Location;
      begin
         if Item.Choice.Pages = Printing.This_Page or else Item.Count >= Printing.Most_Pages
           or else Reader.At_Book_End (Item.Book.all)
           or else (Item.Choice.Pages = Printing.This_Chapter and then Item.Book.Page >= Item.Book.Flow.Pages)
         then
            Item.Finished := True;
            Item.Complete := True;
         else
            Reader.Execute (Item.Book.all, Item.Font, Reader.Next);
            if Item.Book.Status /= Books.Errors.OK or else Reader.Here (Item.Book.all) = Before
              or else (Item.Choice.Pages = Printing.This_Chapter and then Item.Book.Doc.Occurrence /= Item.Chapter)
            then
               Item.Finished := True;
               Item.Complete := Item.Book.Status = Books.Errors.OK;
            end if;
         end if;
      end;
      return True;
   end Next;

   function Drawn (Item : Job) return Natural is (Item.Count);

   function More (Item : Job) return Boolean is (Item.Open and then not Item.Finished);

   function Complete (Item : Job) return Boolean is (Item.Complete);

   procedure Close (Item : in out Job) is
   begin
      if Item.Book /= null then
         Free (Item.Book);
      end if;
      if Item.Live_Device then
         Guikit.Vulkan.Shutdown (Item.Device);
         Item.Live_Device := False;
      end if;
      Item.Open := False;
      Item.Software := False;
      Item.Finished := False;
      Item.Complete := False;
      Item.Count := 0;
   end Close;
end Books.Print_Jobs;
