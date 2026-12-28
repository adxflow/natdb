with Ada.Characters.Handling;

package body NATDB.Backend.Memory.Lexer is
   function Scan (SQL : String) return Token_Vectors.Vector is
      Result : Token_Vectors.Vector;
      P : Integer := SQL'First;

      function At_Char (Ch : Character) return Boolean is
        (P <= SQL'Last and then SQL (P) = Ch);

      function Followed_By (Ch : Character) return Boolean is
        (P < SQL'Last and then SQL (P + 1) = Ch);

      function Digit return Boolean is
        (P <= SQL'Last and then SQL (P) in '0' .. '9');

      function Letter (Ch : Character) return Boolean is
        (Ch in 'a' .. 'z' | 'A' .. 'Z' | '_');

      procedure Emit (Kind : Token_Kind; Image : String; Start : Integer) is
      begin
         Result.Append (Token'(Kind, To_Unbounded_String (Image), Natural (Start - SQL'First + 1)));
      end Emit;

      procedure Bad (Message : String) is
      begin
         raise Statement_Error with Message & " at SQL position" & Integer'Image (P - SQL'First + 1);
      end Bad;

      procedure Quoted (Delimiter : Character; Kind : Token_Kind; Start : Integer) is
         Image : Unbounded_String;
      begin
         P := P + 1;
         while P <= SQL'Last loop
            if SQL (P) = Delimiter then
               P := P + 1;
               if At_Char (Delimiter) then
                  Append (Image, Delimiter);
                  P := P + 1;
               else
                  if Kind = Quoted_Name and then Length (Image) = 0 then
                     Bad ("Empty quoted identifier");
                  end if;
                  Emit (Kind, To_String (Image), Start);
                  return;
               end if;
            else
               Append (Image, SQL (P));
               P := P + 1;
            end if;
         end loop;
         Bad ("Unterminated quoted token");
      end Quoted;

      procedure Number (Start : Integer) is
      begin
         while Digit loop
            P := P + 1;
         end loop;
         if At_Char ('.') then
            P := P + 1;
            while Digit loop
               P := P + 1;
            end loop;
         end if;
         if At_Char ('e') or else At_Char ('E') then
            P := P + 1;
            if At_Char ('+') or else At_Char ('-') then
               P := P + 1;
            end if;
            if not Digit then
               Bad ("Invalid exponent");
            end if;
            while Digit loop
               P := P + 1;
            end loop;
         end if;
         Emit (Number_Literal, SQL (Start .. P - 1), Start);
      end Number;
   begin
      if SQL'Length = 0 then
         raise Statement_Error with "Empty SQL statement";
      end if;
      for Ch of SQL loop
         if Ch = Character'Val (0) then
            raise Statement_Error with "NUL in SQL statement";
         end if;
      end loop;
      while P <= SQL'Last loop
         declare
            Start : constant Integer := P;
            Ch : constant Character := SQL (P);
         begin
            if Ch in ' ' | ASCII.HT | ASCII.LF | ASCII.CR | ASCII.FF then
               P := P + 1;
            elsif Ch = '-' and then Followed_By ('-') then
               P := P + 2;
               while P <= SQL'Last and then SQL (P) not in ASCII.LF | ASCII.CR loop
                  P := P + 1;
               end loop;
            elsif Ch = '/' and then Followed_By ('*') then
               P := P + 2;
               while P <= SQL'Last and then not (At_Char ('*') and then Followed_By ('/')) loop
                  P := P + 1;
               end loop;
               if P > SQL'Last then
                  Bad ("Unterminated comment");
               end if;
               P := P + 2;
            elsif Letter (Ch) then
               P := P + 1;
               while P <= SQL'Last and then (Letter (SQL (P)) or else Digit) loop
                  P := P + 1;
               end loop;
               Emit (Word, Ada.Characters.Handling.To_Upper (SQL (Start .. P - 1)), Start);
            elsif Digit or else (Ch = '.' and then P < SQL'Last
                                  and then SQL (P + 1) in '0' .. '9') then
               Number (Start);
            elsif Ch = ''' then
               Quoted (Ch, Text_Literal, Start);
            elsif Ch = '"' then
               Quoted (Ch, Quoted_Name, Start);
            else
               P := P + 1;
               case Ch is
                  when '?' => Emit (Question, "?", Start);
                  when '(' => Emit (L_Paren, "(", Start);
                  when ')' => Emit (R_Paren, ")", Start);
                  when ',' => Emit (Comma, ",", Start);
                  when '*' => Emit (Star, "*", Start);
                  when ';' => Emit (Semicolon, ";", Start);
                  when '+' => Emit (Plus, "+", Start);
                  when '-' => Emit (Minus, "-", Start);
                  when '=' => Emit (Eq, "=", Start);
                  when '<' =>
                     if At_Char ('=') then
                        P := P + 1; Emit (Le, "<=", Start);
                     elsif At_Char ('>') then
                        P := P + 1; Emit (Ne, "<>", Start);
                     else
                        Emit (Lt, "<", Start);
                     end if;
                  when '>' =>
                     if At_Char ('=') then
                        P := P + 1; Emit (Ge, ">=", Start);
                     else
                        Emit (Gt, ">", Start);
                     end if;
                  when others => Bad ("Unexpected SQL character");
               end case;
            end if;
         end;
      end loop;
      Emit (End_Of_SQL, "", P);
      return Result;
   end Scan;
end NATDB.Backend.Memory.Lexer;
