package body Books.Jobs is
   protected body Cancellation is
      procedure Cancel is
      begin
         Flag := True;
      end Cancel;
      function Requested return Boolean is (Flag);
   end Cancellation;
end Books.Jobs;
