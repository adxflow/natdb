private package NATDB.Backend.Memory.Lexer is
   type Token_Kind is
     (Word, Quoted_Name, Text_Literal, Number_Literal, Question,
      L_Paren, R_Paren, Comma, Star, Semicolon, Plus, Minus,
      Eq, Ne, Lt, Le, Gt, Ge, End_Of_SQL);
   type Token is record
      Kind : Token_Kind;
      Image : Unbounded_String;
      Position : Natural;
   end record;
   package Token_Vectors is new Ada.Containers.Vectors (Positive, Token);
   function Scan (SQL : String) return Token_Vectors.Vector;
end NATDB.Backend.Memory.Lexer;
