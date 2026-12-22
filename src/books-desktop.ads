with Books.Errors;
package Books.Desktop is
   --  First_Path indexes the command line after any smoke-test flag.
   function Run (First_Path : Positive; Headless, Smoke : Boolean) return Books.Errors.Code;
end Books.Desktop;
