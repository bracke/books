with Ada.Characters.Handling;
with Ada.Strings.Fixed;
with Http_Client.Clients;
with Http_Client.Errors;
with Http_Client.Headers;
with Http_Client.Requests;
with Http_Client.Responses;
with Http_Client.Types;
with Http_Client.URI;
with Jsonlib.Documents; use Jsonlib.Documents;
with Jsonlib.Errors;
with Jsonlib.Parsers;
with Books.Dictionaries;

package body Books.Online is
   use Ada.Strings.Unbounded;

   Limit : constant := 1_048_576;

   function Language_Of (Tag : String) return String is
      Dash : constant Natural := Ada.Strings.Fixed.Index (Tag, "-");
      Primary : constant String := Ada.Characters.Handling.To_Lower
        (Tag (Tag'First .. (if Dash = 0 then Tag'Last else Dash - 1)));
   begin
      if Primary'Length not in 2 .. 3 then
         return "en";
      end if;
      for C of Primary loop
         if C not in 'a' .. 'z' then
            return "en";
         end if;
      end loop;
      return Primary;
   end Language_Of;

   function Title (Word : String) return String is
      Hex : constant String := "0123456789ABCDEF";
      Result : Unbounded_String;
   begin
      for C of Word loop
         if C = ' ' then
            Append (Result, '_');
         elsif C in 'A' .. 'Z' | 'a' .. 'z' | '0' .. '9' | '-' | '.' | '_' | '~' then
            Append (Result, C);
         else
            Append (Result, '%' & Hex (Character'Pos (C) / 16 + 1) & Hex (Character'Pos (C) mod 16 + 1));
         end if;
      end loop;
      return To_String (Result);
   end Title;

   function Wiktionary_Address (Word : String) return String is
     ("https://en.wiktionary.org/api/rest_v1/page/definition/" & Title (Word));
   function Wikipedia_Address (Word, Language : String) return String is
     ("https://" & Language_Of (Language) & ".wikipedia.org/api/rest_v1/page/summary/" & Title (Word));

   function Parse (JSON : String; D : in out Document) return Boolean is
      Error : Jsonlib.Errors.Error_Info;
   begin
      Jsonlib.Parsers.Parse (JSON, D, Error, (Max_Depth => 32, Max_Length => Limit, others => <>));
      return not Jsonlib.Errors.Failed (Error) and then D.Kind (D.Root) = Object_Value;
   end Parse;

   function Text_Of (D : Document; Obj : Node; Name : String) return String is
      N : constant Node := (if D.Kind (Obj) = Object_Value then D.Member (Obj, Name) else Obj);
   begin
      return (if Is_Present (N) and then N /= Obj and then D.Kind (N) = String_Value then D.As_String (N) else "");
   end Text_Of;

   function Definitions (JSON, Language : String) return String is
      D : Document;
      Result : Unbounded_String;
      Shown : Natural := 0;
   begin
      if not Parse (JSON, D) then
         return "";
      end if;
      declare
         Wanted : constant String := Language_Of (Language);
         Chosen : Node := D.Member (D.Root, Wanted);
      begin
         if not Is_Present (Chosen) then
            Chosen := D.Member (D.Root, "en");
         end if;
         if not Is_Present (Chosen) and then D.Length (D.Root) > 0 then
            Chosen := D.Element (D.Root, 1);
         end if;
         if not Is_Present (Chosen) or else D.Kind (Chosen) /= Array_Value then
            return "";
         end if;
         for I in 1 .. D.Length (Chosen) loop
            declare
               Part : constant Node := D.Element (Chosen, I);
               List : constant Node := (if D.Kind (Part) = Object_Value then D.Member (Part, "definitions") else Part);
               Number : Natural := 0;
            begin
               if Is_Present (List) and then List /= Part and then D.Kind (List) = Array_Value then
                  for J in 1 .. D.Length (List) loop
                     exit when Shown = 8;
                     declare
                        Item : constant Node := D.Element (List, J);
                        Line : constant String := Dictionaries.Plain_Text (Text_Of (D, Item, "definition"));
                     begin
                        if Line /= "" then
                           if Number = 0 then
                              if Length (Result) > 0 then
                                 Append (Result, ASCII.LF);
                              end if;
                              Append (Result, Text_Of (D, Part, "partOfSpeech")
                                      & (if Text_Of (D, Part, "language") = "" then ""
                                         else " (" & Text_Of (D, Part, "language") & ")") & ASCII.LF);
                           end if;
                           Number := Number + 1;
                           Shown := Shown + 1;
                           Append (Result, Ada.Strings.Fixed.Trim (Natural'Image (Number), Ada.Strings.Left) & ". "
                                   & Line & ASCII.LF);
                        end if;
                     end;
                  end loop;
               end if;
            end;
         end loop;
      end;
      declare
         R : constant String := To_String (Result);
      begin
         return (if R = "" then "" else R (R'First .. R'Last - 1));
      end;
   end Definitions;

   function Summary (JSON : String) return String is
      D : Document;
   begin
      if not Parse (JSON, D) or else Text_Of (D, D.Root, "type") = "disambiguation" then
         return "";
      end if;
      return Text_Of (D, D.Root, "title") & ASCII.LF & Dictionaries.Plain_Text (Text_Of (D, D.Root, "extract"));
   end Summary;

   procedure Fetch (Address : String; Body_Text : out Unbounded_String; Result : out Outcome) is
      use type Http_Client.Errors.Result_Status;
      Item : Http_Client.Clients.Client;
      Link : Http_Client.URI.URI_Reference;
      Request : Http_Client.Requests.Request;
      Answer : Http_Client.Clients.Redirect_Result;
      Headers : Http_Client.Headers.Header_List := Http_Client.Headers.Empty;
      Options : Http_Client.Clients.Execution_Options := Http_Client.Clients.Default_Execution_Options;
   begin
      Body_Text := Null_Unbounded_String;
      Result := Failed;
      Options.Max_Response_Size := Limit + 65_536;
      Options.Max_Body_Size := Limit;
      Options.Timeouts := (Connect => 5_000, Read => 8_000, Write => 5_000);
      Options.Protocol_Policy := Http_Client.Clients.Force_HTTP_1_1;
      if Http_Client.Clients.Initialize (Item) /= Http_Client.Errors.Ok
        or else Http_Client.URI.Parse (Address, Link) /= Http_Client.Errors.Ok
        or else Http_Client.Headers.Add (Headers, "User-Agent", "Books-EPUB-reader/0.1") /= Http_Client.Errors.Ok
        or else Http_Client.Headers.Add (Headers, "Accept", "application/json") /= Http_Client.Errors.Ok
        or else Http_Client.Requests.Create (Http_Client.Types.GET, Link, Request, Headers) /= Http_Client.Errors.Ok
        or else Http_Client.Clients.Execute_Following_Redirects (Item, Request, Answer, Options)
          /= Http_Client.Errors.Ok
      then
         return;
      end if;
      case Http_Client.Responses.Status_Code (Answer.Final_Response) is
         when 200 =>
            Body_Text := To_Unbounded_String (Http_Client.Responses.Response_Body (Answer.Final_Response));
            Result := Found;
         when 404 =>
            Result := Missing;
         when others =>
            null;
      end case;
   exception
      when others =>
         Result := Failed;
   end Fetch;

   procedure Look_Up (Word, Language : String; Text : out Unbounded_String; From : out Site;
                      Result : out Outcome) is
      Answer : Unbounded_String;
      Got : Outcome;
   begin
      Text := Null_Unbounded_String;
      From := Wiktionary;
      Fetcher (Wiktionary_Address (Word), Answer, Got);
      if Got = Found then
         Text := To_Unbounded_String (Definitions (To_String (Answer), Language));
         if Length (Text) > 0 then
            Result := Found;
            return;
         end if;
      elsif Got = Failed then
         Result := Failed;
         return;
      end if;
      From := Wikipedia;
      Fetcher (Wikipedia_Address (Word, Language), Answer, Got);
      if Got = Found then
         Text := To_Unbounded_String (Summary (To_String (Answer)));
      end if;
      Result := (if Length (Text) > 0 then Found elsif Got = Failed then Failed else Missing);
   end Look_Up;
end Books.Online;
