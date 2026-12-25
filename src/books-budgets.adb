with Ada.Unchecked_Deallocation;

package body Books.Budgets is
   use Books.Limits;
   type Amounts is array (Pool) of Size;
   Caps : constant Amounts := [Images => Image_Cache, Fonts => Font_Cache, Layouts => Layout_Cache,
                               Indexes => Index_Cache, Documents => Document_Cache, Inner_Books => Inner_Cache,
                               Snapshots => Snapshot_Cache, Decoding => Decode_Scratch, Reflows => Reflow_Work,
                               Searches => Search_Results, Display => Display_Buffers];
   procedure Free is new Ada.Unchecked_Deallocation (Charge, Reference);
   protected Totals is
      procedure Claim (Kind : Pool; Bytes : Size; Success : out Boolean);
      procedure Release (Kind : Pool; Bytes : Size);
      function Current (Kind : Pool) return Size;
   private
      Live : Amounts := [others => 0];
   end Totals;
   protected body Totals is
      procedure Claim (Kind : Pool; Bytes : Size; Success : out Boolean) is
      begin
         Success := Fits (Live (Kind), Bytes, Caps (Kind));
         if Success then
            Live (Kind) := Live (Kind) + Bytes;
         end if;
      end Claim;
      procedure Release (Kind : Pool; Bytes : Size) is
      begin
         Live (Kind) := Live (Kind) - Bytes;
      end Release;
      function Current (Kind : Pool) return Size is (Live (Kind));
   end Totals;

   function Used (Kind : Pool) return Size is (Totals.Current (Kind));
   function Capacity (Kind : Pool) return Size is (Caps (Kind));

   overriding procedure Adjust (Value : in out Lease) is
   begin
      if Value.Item /= null then
         System.Atomic_Counters.Increment (Value.Item.Count);
      end if;
   end Adjust;

   overriding procedure Finalize (Value : in out Lease) is
      Last : Reference := Value.Item;
   begin
      Value.Item := null;
      if Last /= null and then System.Atomic_Counters.Decrement (Last.Count) then
         Totals.Release (Last.Kind, Last.Bytes);
         Free (Last);
      end if;
   end Finalize;

   procedure Release (Value : in out Lease) is
   begin
      Finalize (Value);
   end Release;

   function Reserve (Value : in out Lease; Kind : Pool; Bytes : Size) return Boolean is
      Accepted : Boolean;
   begin
      Finalize (Value);
      Value.Item := new Charge'(Count => <>, Kind => Kind, Bytes => Bytes);
      Totals.Claim (Kind, Bytes, Accepted);
      if not Accepted then
         Free (Value.Item);
      end if;
      return Accepted;
   end Reserve;
end Books.Budgets;
