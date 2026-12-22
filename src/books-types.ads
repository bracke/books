with Interfaces;
package Books.Types with Pure is
   type Session_ID is new Positive;
   type Occurrence_ID is new Positive;
   type Generation is range 1 .. 2 ** 63 - 1;
   type Publication_ID is array (1 .. 32) of Interfaces.Unsigned_8;
   type Scalar_Boundary is new Natural;
   type Affinity is (Before, After);
   type Job_Key is record
      Session : Session_ID;
      Source, Request : Generation;
   end record;
   --  A result may only be installed into the exact request that issued it.
   function Current (Result, Active : Job_Key) return Boolean is (Result = Active);
end Books.Types;
