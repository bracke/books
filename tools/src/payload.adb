with Ada.Streams.Stream_IO;
package body Payload is
   function Same (Left, Right : String) return Boolean is
      package IO renames Ada.Streams.Stream_IO;
      use Ada.Streams;
      A, B : IO.File_Type;
      X, Y : Stream_Element_Array (1 .. 32768);
      P, Q : Stream_Element_Offset;
   begin
      IO.Open (A, IO.In_File, Left);
      IO.Open (B, IO.In_File, Right);
      loop
         IO.Read (A, X, P);
         IO.Read (B, Y, Q);
         exit when P /= Q or else X (1 .. P) /= Y (1 .. Q) or else P = 0;
      end loop;
      IO.Close (A);
      IO.Close (B);
      return P = 0 and then Q = 0;
   end Same;
end Payload;
