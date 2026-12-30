with Books.Limits;
with Ada.Streams;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Ada.Unchecked_Deallocation;
with Interfaces;
with Ada.Containers;
with Videolib;
with Videolib.Rendering;
with Videolib.Thumbnails;

package body Books.Media is
   use Books.Errors;
   use type Imagelib.Outcome, Imagelib.Format, Limits.Size;
   type Buffer is access Imagelib.Byte_Array;
   procedure Free is new Ada.Unchecked_Deallocation (Imagelib.Byte_Array, Buffer);
   procedure Decode
     (Book : in out Containers.Source; Path : String; Stop : Jobs.Cancellation; Result : out Picture;
      Status : out Errors.Code; Side : Positive := 768)
   is
      Data : constant Containers.Resource := Containers.Read (Book, Path, Stop, 8_388_608);
   begin
      Result := (others => <>);
      Status := Data.Status;
      if Status = OK then
         Decode_Data (To_String (Data.Data), Stop, Result, Status, Side);
      end if;
   end Decode;

   procedure Decode_Data
     (Bytes : String; Stop : Jobs.Cancellation; Result : out Picture; Status : out Errors.Code;
      Side : Positive := 768)
   is
      Bounds : constant Imagelib.Limits := (16_384, 8_388_608, 8_388_608);
      Raw : Buffer;
      Source : Imagelib.Image;
      Outcome : Imagelib.Outcome;
      Pixels : Guikit.Shared_Bytes.Byte_Vectors.Vector;
      Scratch : Budgets.Lease;
      Declared_Width, Declared_Height : Natural;
      Waited : Natural := 0;
      Need : Limits.Size;
   begin
      Result := (others => <>);
      Status := OK;
      if Bytes'Length > 8_388_608 then
         Status := Too_Large;
         return;
      end if;
      Raw := new Imagelib.Byte_Array (1 .. Ada.Streams.Stream_Element_Offset (Bytes'Length));
      for I in Raw'Range loop
         Raw (I) := Character'Pos (Bytes (Bytes'First + Integer (I) - 1));
      end loop;
      --  The bytes decide the format, whatever the manifest declares.
      if Imagelib.Detect (Raw.all) = Imagelib.Unknown then
         Free (Raw);
         Status := Unsupported_Content;
         return;
      end if;
      --  The decode's working memory: the encoded bytes and the pixels the
      --  header declares (the most Bounds lets through when it declares
      --  none), held until the decode and its copy are done. A decode
      --  waits while others hold the pool, at most ten seconds (one decode
      --  within Bounds always fits).
      if Imagelib.Extent (Raw.all, Declared_Width, Declared_Height)
        and then Imagelib.Within (Declared_Width, Declared_Height, Bounds)
      then
         Need := Limits.Size (Declared_Width) * Limits.Size (Declared_Height);
      else
         Need := Limits.Size (Bounds.Max_Source_Pixels);
      end if;
      Need := Limits.Size (Bytes'Length) + 4 * Need;
      while not Budgets.Reserve (Scratch, Budgets.Decoding, Need) loop
         if Waited = 2_000 then
            Free (Raw);
            Status := Too_Large;
            return;
         elsif Stop.Requested then
            Free (Raw);
            Status := Stopped;
            return;
         end if;
         delay 0.005;
         Waited := Waited + 1;
      end loop;
      Imagelib.Decode
        (Raw.all, Source, Outcome, Result.Links, Max_Side => Natural'Min (Side, 2_048), Bounds => Bounds);
      Free (Raw);
      if Stop.Requested then
         Status := Stopped;
      elsif Outcome /= Imagelib.Decoded or else Source.Width = 0 or else Source.Height = 0 then
         Status := (if Outcome in Imagelib.Over_Limit | Imagelib.Out_Of_Memory then Too_Large else Unsupported_Content);
      elsif not Budgets.Reserve (Result.Reservation, Budgets.Images, Limits.Size (Source.Pixels.Length)) then
         Status := Too_Large;
      else
         Pixels.Reserve_Capacity (Source.Pixels.Length);
         for B of Source.Pixels loop
            Pixels.Append (Interfaces.Unsigned_8 (B));
         end loop;
         Result.Width := Source.Width;
         Result.Height := Source.Height;
         --  A drawing's links, the first 4,096 of them.
         if Natural (Result.Links.Length) > 4_096 then
            Result.Links.Set_Length (4_096);
         end if;
         Result.Pixels := Guikit.Shared_Bytes.To_Shared (Pixels);
      end if;
   exception
      when Storage_Error | Constraint_Error =>
         Free (Raw);
         Status := Too_Large;
   end Decode_Data;

   procedure Video_Still
     (Book : in out Containers.Source; Path : String; Stop : Jobs.Cancellation; Result : out Picture;
      Status : out Errors.Code; Side : Positive := 768; Width, Height : Natural := 0)
   is
      use type Videolib.Status_Code;
      Pixels : Guikit.Shared_Bytes.Byte_Vectors.Vector;
      Still : Imagelib.Image;
      Found : Boolean := False;
   begin
      Result := (others => <>);
      Status := OK;
      declare
         Data : constant Containers.Resource := Containers.Read_Head (Book, Path, Stop, Limits.Max_Video_Still);
      begin
         if Data.Status in Stopped | Source_Changed then
            Status := Data.Status;
            return;
         elsif Data.Status = OK then
            declare
               Size : constant Natural := Length (Data.Data);
               Raw : Buffer := new Imagelib.Byte_Array (1 .. Ada.Streams.Stream_Element_Offset (Size));
               Report : Videolib.Thumbnails.Thumbnail_Report;
               Code : Videolib.Status_Code;
               From : Natural := 1;
            begin
               while From <= Size loop
                  declare
                     Last : constant Natural := Natural'Min (Size, From + 65_535);
                     Part : constant String := Slice (Data.Data, From, Last);
                  begin
                     for I in Part'Range loop
                        Raw (Ada.Streams.Stream_Element_Offset (From + I - Part'First)) := Character'Pos (Part (I));
                     end loop;
                     From := Last + 1;
                  end;
               end loop;
               Videolib.Thumbnails.Extract_Memory
                 (Raw.all,
                  (Videolib.Thumbnails.Default_Request with delta
                     Render => (Videolib.Rendering.Default_Options with delta
                                  Mode => Videolib.Rendering.Fit_Within, Width => Natural'Min (Side, 2_048),
                                  Height => Natural'Min (Side, 2_048))),
                  Still, Report, Code);
               Free (Raw);
               Found := Code = Videolib.Ok and then Still.Width > 0 and then Still.Height > 0
                 and then Natural (Still.Pixels.Length) = 4 * Still.Width * Still.Height;
            exception
               when Storage_Error | Constraint_Error =>
                  Free (Raw);
            end;
         end if;
      end;
      if Stop.Requested then
         Status := Stopped;
         return;
      end if;
      if Found then
         if not Budgets.Reserve (Result.Reservation, Budgets.Images, Limits.Size (Still.Pixels.Length)) then
            Status := Too_Large;
            return;
         end if;
         Pixels.Reserve_Capacity (Still.Pixels.Length);
         for B of Still.Pixels loop
            Pixels.Append (Interfaces.Unsigned_8 (B));
         end loop;
         Result.Width := Still.Width;
         Result.Height := Still.Height;
      else
         declare
            W0 : constant Positive := (if Width = 0 then 300 else Natural'Min (Width, 16_384));
            H0 : constant Positive := (if Height = 0 then (if Width = 0 then 150 else W0 / 2 + 1)
                                       else Natural'Min (Height, 16_384));
            Fit : constant Float := Float'Min (1.0, Float (Natural'Min (Side, 2_048)) / Float (Natural'Max (W0, H0)));
            W : constant Positive := Positive'Max (1, Integer (Float (W0) * Fit));
            H : constant Positive := Positive'Max (1, Integer (Float (H0) * Fit));
         begin
            if not Budgets.Reserve (Result.Reservation, Budgets.Images, Limits.Size (4 * W * H)) then
               Status := Too_Large;
               return;
            end if;
            Pixels.Reserve_Capacity (Ada.Containers.Count_Type (4 * W * H));
            for I in 1 .. W * H loop
               Pixels.Append (24);
               Pixels.Append (24);
               Pixels.Append (24);
               Pixels.Append (255);
            end loop;
            Result.Width := W;
            Result.Height := H;
         end;
      end if;
      Result.Pixels := Guikit.Shared_Bytes.To_Shared (Pixels);
   end Video_Still;

   procedure Sound_Bar (Result : out Picture; Status : out Errors.Code; Width : Natural := 0) is
      W : constant Positive := (if Width = 0 then 300 else Integer'Max (40, Natural'Min (Width, 2_048)));
      H : constant := 40;
      Pixels : Guikit.Shared_Bytes.Byte_Vectors.Vector;
   begin
      Result := (others => <>);
      Status := OK;
      if not Budgets.Reserve (Result.Reservation, Budgets.Images, Limits.Size (4 * W * H)) then
         Status := Too_Large;
         return;
      end if;
      Pixels.Reserve_Capacity (Ada.Containers.Count_Type (4 * W * H));
      for I in 1 .. W * H loop
         Pixels.Append (40);
         Pixels.Append (40);
         Pixels.Append (40);
         Pixels.Append (255);
      end loop;
      Result.Width := W;
      Result.Height := H;
      Result.Pixels := Guikit.Shared_Bytes.To_Shared (Pixels);
   end Sound_Bar;
end Books.Media;
