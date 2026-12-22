--  Owned by the caller for the lifetime of a single operation. Never reset.
package Books.Jobs is
   protected type Cancellation is
      procedure Cancel;
      function Requested return Boolean;
   private
      Flag : Boolean := False;
   end Cancellation;
end Books.Jobs;
