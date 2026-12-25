with Books.Limits;
with Ada.Streams;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Ada.Unchecked_Deallocation;
with Interfaces;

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
end Books.Media;
