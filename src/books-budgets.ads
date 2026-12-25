private with Ada.Finalization;
private with System.Atomic_Counters;
with Books.Limits;

package Books.Budgets is
   type Pool is (Images, Fonts, Layouts, Indexes, Documents, Inner_Books, Snapshots,
                 Decoding, Reflows, Searches, Display);
   --  The most a pool holds at once.
   function Capacity (Kind : Pool) return Limits.Size;
   type Lease is private;
   --  Copies share a reservation until the last holder goes out of scope.
   --  Reserve releases any previous reservation in Value, even on failure.
   function Reserve (Value : in out Lease; Kind : Pool; Bytes : Limits.Size) return Boolean;
   function Used (Kind : Pool) return Limits.Size;
   --  Give up Value's share of its reservation.
   procedure Release (Value : in out Lease);
private
   type Charge is record
      Count : System.Atomic_Counters.Atomic_Counter;
      Kind : Pool;
      Bytes : Limits.Size;
   end record;
   type Reference is access Charge;
   type Lease is new Ada.Finalization.Controlled with record
      Item : Reference := null;
   end record;
   overriding procedure Adjust (Value : in out Lease);
   overriding procedure Finalize (Value : in out Lease);
end Books.Budgets;
