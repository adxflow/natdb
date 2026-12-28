with NATDB.Backend.Memory.Lexer; use NATDB.Backend.Memory.Lexer;
with NATDB.Backend.Memory.Values;

package body NATDB.Backend.Memory.Parser is
   function Parse (SQL : String) return Command_Type is
      Tokens : constant Token_Vectors.Vector := Scan (SQL);
      P : Positive := 1;
      Cmd : Command_Type;
      Depth : Natural := 0;

      function Current return Token is (Tokens.Element (P));
      function Is_Kind (Kind : Token_Kind) return Boolean is (Current.Kind = Kind);
      function Is_Word (Image : String) return Boolean is
        (Current.Kind = Word and then Current.Image = Image);
      procedure Advance is
      begin
         if not Is_Kind (End_Of_SQL) then
            P := P + 1;
         end if;
      end Advance;
      procedure Fail (Message : String) is
      begin
         raise Statement_Error with Message & " at SQL position" & Natural'Image (Current.Position);
      end Fail;
      function Take (Kind : Token_Kind) return Boolean is
      begin
         if Is_Kind (Kind) then
            Advance;
            return True;
         end if;
         return False;
      end Take;
      function Take (Image : String) return Boolean is
      begin
         if Is_Word (Image) then
            Advance;
            return True;
         end if;
         return False;
      end Take;
      procedure Need (Kind : Token_Kind) is
      begin
         if not Take (Kind) then
            Fail ("Expected " & Token_Kind'Image (Kind));
         end if;
      end Need;
      procedure Need (Image : String) is
      begin
         if not Take (Image) then
            Fail ("Expected " & Image);
         end if;
      end Need;

      function Name return Unbounded_String is
         T : constant Token := Current;
      begin
         if T.Kind = Word then
            if To_String (T.Image) in
              "CREATE" | "DROP" | "TABLE" | "INSERT" | "INTO" | "VALUES" |
              "SELECT" | "FROM" | "WHERE" | "UPDATE" | "SET" | "DELETE" |
              "AND" | "OR" | "NOT" | "NULL" | "TRUE" | "FALSE" | "IS" |
              "AS" | "COUNT" | "ORDER" | "BY" | "ASC" | "DESC" |
              "DISTINCT" | "PRIMARY" | "KEY"
            then
               Fail ("Reserved word used as identifier");
            end if;
         elsif T.Kind /= Quoted_Name then
            Fail ("Expected identifier");
         end if;
         Advance;
         return T.Image;
      end Name;

      function Unsigned_Integer return Natural is
         T : constant Token := Current;
      begin
         Need (Number_Literal);
         for Ch of To_String (T.Image) loop
            if Ch not in '0' .. '9' then
               Fail ("Expected unsigned integer");
            end if;
         end loop;
         return Natural'Value (To_String (T.Image));
      exception
         when Constraint_Error => raise Statement_Error with "Invalid size or precision";
      end Unsigned_Integer;

      function Operand return Operand_Type is
         T : constant Token := Current;
      begin
         if Take (Question) then
            Cmd.Parameter_Count := Cmd.Parameter_Count + 1;
            return (Kind => Parameter, Position => Cmd.Parameter_Count);
         elsif Take ("NULL") then
            return (Kind => Literal, Item => Null_Value);
         elsif Take ("TRUE") then
            return (Kind => Literal, Item => Values.Make (Boolean_Type'(True)));
         elsif Take ("FALSE") then
            return (Kind => Literal, Item => Values.Make (Boolean_Type'(False)));
         elsif Take (Text_Literal) then
            return (Kind => Literal, Item => Values.Make (To_String (T.Image)));
         elsif Take (Number_Literal) then
            return (Kind => Literal, Item => Values.Number (To_String (T.Image)));
         elsif Take (Minus) or else Take (Plus) then
            declare
               Num : constant Token := Current;
            begin
               Need (Number_Literal);
               return (Kind => Literal, Item => Values.Number (To_String (T.Image & Num.Image)));
            end;
         else
            return (Kind => Column_Reference, Name => Name);
         end if;
      end Operand;

      function Add (Node : Condition_Type) return Positive is
      begin
         Cmd.Conditions.Append (Node);
         return Cmd.Conditions.Last_Index;
      end Add;

      function Predicate return Positive;
      function Factor return Positive is
         Result : Positive;
      begin
         Depth := Depth + 1;
         if Depth > 128 then
            Fail ("SQL predicate nesting exceeds 128");
         end if;
         if Take ("NOT") then
            Result := Add ((Kind => Logical_Not, Child => Factor));
         elsif Take (L_Paren) then
            Result := Predicate;
            Need (R_Paren);
         else
            declare
               L : constant Operand_Type := Operand;
               Op : Comparison;
            begin
               if Take ("IS") then
                  if Take ("NOT") then
                     Need ("NULL");
                     Result := Add ((Kind => Is_Not_Null_Test, Expr => L));
                  else
                     Need ("NULL");
                     Result := Add ((Kind => Is_Null_Test, Expr => L));
                  end if;
               else
                  case Current.Kind is
                     when Eq => Op := Equal;
                     when Ne => Op := Not_Equal;
                     when Lt => Op := Less;
                     when Le => Op := Less_Equal;
                     when Gt => Op := Greater;
                     when Ge => Op := Greater_Equal;
                     when others => Fail ("Expected comparison"); Op := Equal;
                  end case;
                  Advance;
                  Result := Add ((Kind => Compare, Op => Op, Left => L, Right => Operand));
               end if;
            end;
         end if;
         Depth := Depth - 1;
         return Result;
      end Factor;

      function Term return Positive is
         Result : Positive := Factor;
      begin
         while Take ("AND") loop
            Result := Add ((Kind => Logical_And, L => Result, R => Factor));
         end loop;
         return Result;
      end Term;

      function Predicate return Positive is
         Result : Positive := Term;
      begin
         while Take ("OR") loop
            Result := Add ((Kind => Logical_Or, L => Result, R => Term));
         end loop;
         return Result;
      end Predicate;

      procedure Where_Clause is
      begin
         if Take ("WHERE") then
            Cmd.Root := Predicate;
         end if;
      end Where_Clause;

      function Column return Column_Type is
         C : Column_Type;
         Size : Natural;
      begin
         C.Name := Name;
         if Take ("INTEGER") or else Take ("BIGINT") then
            C.Kind := Integer_Kind;
         elsif Take ("DOUBLE") then
            Need ("PRECISION");
            C.Kind := Float_Kind;
         elsif Take ("REAL") or else Take ("FLOAT") then
            C.Kind := Float_Kind;
         elsif Take ("DECIMAL") or else Take ("NUMERIC") then
            C.Kind := Decimal_Kind;
            Need (L_Paren);
            Size := Unsigned_Integer;
            Need (Comma);
            if Size /= 18 or else Unsigned_Integer /= 8 then
               Fail ("Only DECIMAL(18,8) is supported");
            end if;
            Need (R_Paren);
         elsif Take ("VARCHAR") or else Take ("CHAR") then
            C.Kind := Text_Kind;
            Need (L_Paren);
            C.Max_Bytes := Unsigned_Integer;
            if C.Max_Bytes = 0 then
               Fail ("Character length must be positive");
            end if;
            Need (R_Paren);
         elsif Take ("BOOLEAN") then
            C.Kind := Boolean_Kind;
         elsif Take ("TIMESTAMP") then
            C.Kind := Time_Kind;
         elsif Take ("BLOB") then
            C.Kind := Binary_Kind;
         else
            Fail ("Unsupported column type");
         end if;
         loop
            if Take ("PRIMARY") then
               Need ("KEY");
               if C.Primary_Key then
                  Fail ("Duplicate PRIMARY KEY");
               end if;
               C.Primary_Key := True;
            elsif Take ("NOT") then
               Need ("NULL");
               if C.Required then
                  Fail ("Duplicate NOT NULL");
               end if;
               C.Required := True;
            else
               exit;
            end if;
         end loop;
         C.Required := C.Required or C.Primary_Key;
         return C;
      end Column;

      procedure Create_Command is
      begin
         Cmd.Kind := Create_Table;
         Need ("TABLE");
         Cmd.Table_Name := Name;
         Need (L_Paren);
         loop
            Cmd.Columns.Append (Column);
            exit when not Take (Comma);
         end loop;
         Need (R_Paren);
      end Create_Command;

      procedure Insert_Command is
      begin
         Cmd.Kind := Insert_Row;
         Need ("INTO");
         Cmd.Table_Name := Name;
         if Take (L_Paren) then
            loop
               Cmd.Names.Append (Name);
               exit when not Take (Comma);
            end loop;
            Need (R_Paren);
         end if;
         Need ("VALUES");
         Need (L_Paren);
         loop
            Cmd.Operands.Append (Operand);
            exit when not Take (Comma);
         end loop;
         Need (R_Paren);
      end Insert_Command;

      procedure Select_Command is
      begin
         Cmd.Kind := Select_Rows;
         Cmd.Distinct := Take ("DISTINCT");
         if Take (Star) then
            Cmd.All_Columns := True;
         elsif Take ("COUNT") then
            Cmd.Count_Only := True;
            Need (L_Paren);
            Need (Star);
            Need (R_Paren);
            if Take ("AS") then
               Cmd.Count_Name := Name;
            else
               Cmd.Count_Name := To_Unbounded_String ("COUNT(*)");
            end if;
         else
            loop
               declare
                  Item : Projection_Type;
               begin
                  Item.Expr := Operand;
                  if Take ("AS") then
                     Item.Alias_Name := Name;
                  end if;
                  Cmd.Projections.Append (Item);
               end;
               exit when not Take (Comma);
            end loop;
         end if;
         Need ("FROM");
         Cmd.Table_Name := Name;
         Where_Clause;
         if Take ("ORDER") then
            Need ("BY");
            loop
               declare
                  Key : Sort_Key;
               begin
                  Key.Name := Name;
                  if Take ("DESC") then
                     Key.Descending := True;
                  elsif Take ("ASC") then
                     null;
                  end if;
                  Cmd.Sort.Append (Key);
               end;
               exit when not Take (Comma);
            end loop;
         end if;
         if Cmd.Count_Only and then (Cmd.Distinct or else not Cmd.Sort.Is_Empty) then
            Fail ("COUNT(*) cannot be combined with DISTINCT or ORDER BY in Memory");
         end if;
      end Select_Command;

      procedure Update_Command is
      begin
         Cmd.Kind := Update_Rows;
         Cmd.Table_Name := Name;
         Need ("SET");
         loop
            Cmd.Names.Append (Name);
            Need (Eq);
            Cmd.Operands.Append (Operand);
            exit when not Take (Comma);
         end loop;
         Where_Clause;
      end Update_Command;
   begin
      if Take ("CREATE") then
         Create_Command;
      elsif Take ("DROP") then
         Cmd.Kind := Drop_Table;
         Need ("TABLE");
         Cmd.Table_Name := Name;
      elsif Take ("INSERT") then
         Insert_Command;
      elsif Take ("SELECT") then
         Select_Command;
      elsif Take ("UPDATE") then
         Update_Command;
      elsif Take ("DELETE") then
         Cmd.Kind := Delete_Rows;
         Need ("FROM");
         Cmd.Table_Name := Name;
         Where_Clause;
      else
         Fail ("Unsupported SQL statement");
      end if;
      if Take (Semicolon) then
         null;
      end if;
      Need (End_Of_SQL);
      return Cmd;
   end Parse;
end NATDB.Backend.Memory.Parser;
