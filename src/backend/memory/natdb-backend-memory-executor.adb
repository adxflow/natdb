with Ada.Containers;
with NATDB.Backend.Memory.Storage; use NATDB.Backend.Memory.Storage;
with NATDB.Backend.Memory.Values; use NATDB.Backend.Memory.Values;

package body NATDB.Backend.Memory.Executor is
   use type Ada.Containers.Count_Type;
   procedure Run (Tables : in out Table_Vectors.Vector; Cmd : Command_Type;
                  Bindings : Value_Vectors.Vector; Results : out Result_Type) is
      Table_Index : constant Natural := Find_Table (Tables, Cmd.Table_Name);

      procedure Apply (Table : in out Table_Type) is
         Targets : Index_Vectors.Vector;
         Sort_Columns : Index_Vectors.Vector;

         procedure Validate (Expr : Operand_Type; Allow_Column : Boolean := True) is
         begin
            if Expr.Kind = Column_Reference then
               if not Allow_Column then
                  raise Statement_Error with "Column reference not allowed in VALUES";
               end if;
               declare
                  Index : constant Positive := Find_Column (Table, Expr.Name);
                  pragma Unreferenced (Index);
               begin
                  null;
               end;
            end if;
         end Validate;

         function Kind_Of (Expr : Operand_Type) return Value_Kind is
         begin
            case Expr.Kind is
               when Literal => return Expr.Item.Kind;
               when Parameter => return Bindings.Element (Expr.Position).Kind;
               when Column_Reference =>
                  return Table.Columns.Element (Find_Column (Table, Expr.Name)).Kind;
            end case;
         end Kind_Of;

         function Resolve (Expr : Operand_Type; Row : Row_Type) return Value_Type is
         begin
            case Expr.Kind is
               when Literal => return Expr.Item;
               when Parameter => return Bindings.Element (Expr.Position);
               when Column_Reference => return Row.Element (Find_Column (Table, Expr.Name));
            end case;
         end Resolve;

         package Truth_Vectors is new Ada.Containers.Vectors (Positive, Truth_Type);
         function Matches (Row : Row_Type) return Boolean is
            Truth : Truth_Vectors.Vector;
         begin
            if Cmd.Root = 0 then
               return True;
            end if;
            -- Post-order arena: evaluate iteratively, so long AND/OR chains
            -- do not grow the call stack. SQL NULL follows three-valued logic.
            for Node of Cmd.Conditions loop
               case Node.Kind is
                  when Compare =>
                     Truth.Append (Test (Resolve (Node.Left, Row), Resolve (Node.Right, Row), Node.Op));
                  when Is_Null_Test =>
                     Truth.Append
                       (if Resolve (Node.Expr, Row).Kind = Null_Kind then True_Value else False_Value);
                  when Is_Not_Null_Test =>
                     Truth.Append
                       (if Resolve (Node.Expr, Row).Kind /= Null_Kind then True_Value else False_Value);
                  when Logical_And =>
                     Truth.Append (SQL_And (Truth.Element (Node.L), Truth.Element (Node.R)));
                  when Logical_Or =>
                     Truth.Append (SQL_Or (Truth.Element (Node.L), Truth.Element (Node.R)));
                  when Logical_Not =>
                     Truth.Append (SQL_Not (Truth.Element (Node.Child)));
               end case;
            end loop;
            return Truth.Element (Cmd.Root) = True_Value;
         end Matches;

         procedure Prepare_Targets is
         begin
            if Cmd.Names.Is_Empty then
               for J in Table.Columns.First_Index .. Table.Columns.Last_Index loop
                  Targets.Append (J);
               end loop;
            else
               for Name of Cmd.Names loop
                  declare
                     J : constant Positive := Find_Column (Table, Name);
                  begin
                     if Targets.Contains (J) then
                        raise Statement_Error with "Duplicate target column";
                     end if;
                     Targets.Append (J);
                  end;
               end loop;
            end if;
            if Targets.Length /= Cmd.Operands.Length then
               raise Statement_Error with "Column and value counts differ";
            end if;
            for J in Targets.First_Index .. Targets.Last_Index loop
               declare
                  Expr : constant Operand_Type := Cmd.Operands.Element (J);
                  Target : constant Data_Kind := Table.Columns.Element (Targets.Element (J)).Kind;
               begin
                  Validate (Expr, Cmd.Kind /= Insert_Row);
                  if not Assignable (Kind_Of (Expr), Target) then
                     raise Statement_Error with "Incompatible column value";
                  end if;
               end;
            end loop;
         end Prepare_Targets;

         procedure Assign_Values (Row : in out Row_Type; Original : Row_Type) is
         begin
            for J in Targets.First_Index .. Targets.Last_Index loop
               declare
                  K : constant Positive := Targets.Element (J);
                  V : constant Value_Type := Checked_Value
                    (Table.Columns.Element (K), Resolve (Cmd.Operands.Element (J), Original));
               begin
                  Row.Replace_Element (K, V);
               end;
            end loop;
         end Assign_Values;

         procedure Select_Data is
            -- Sort row indices rather than copying all source rows.
            -- Results still own detached values.
            Selected : Index_Vectors.Vector;
            function Before (L, R : Positive) return Boolean is
               Left_Row : constant Row_Vectors.Constant_Reference_Type :=
                 Table.Rows.Constant_Reference (L);
               Right_Row : constant Row_Vectors.Constant_Reference_Type :=
                 Table.Rows.Constant_Reference (R);
               C : Integer;
            begin
               for J in Sort_Columns.First_Index .. Sort_Columns.Last_Index loop
                  declare
                     K : constant Positive := Sort_Columns.Element (J);
                     A : constant Value_Vectors.Constant_Reference_Type :=
                       Left_Row.Constant_Reference (K);
                     B : constant Value_Vectors.Constant_Reference_Type :=
                       Right_Row.Constant_Reference (K);
                  begin
                     if A.Kind = Null_Kind then
                        C := (if B.Kind = Null_Kind then 0 else 1);
                     elsif B.Kind = Null_Kind then
                        C := -1;
                     else
                        C := Compare_Values (A, B);
                     end if;
                     if C /= 0 then
                        return (if Cmd.Sort.Element (J).Descending then C > 0 else C < 0);
                     end if;
                  end;
               end loop;
               return False;
            end Before;
            package Sorting is new Index_Vectors.Generic_Sorting ("<" => Before);
         begin
            if Cmd.Count_Only then
               Results.Columns.Append (Cmd.Count_Name);
            elsif Cmd.All_Columns then
               for C of Table.Columns loop
                  Results.Columns.Append (C.Name);
               end loop;
            else
               for P of Cmd.Projections loop
                  Validate (P.Expr);
                  if Length (P.Alias_Name) /= 0 then
                     Results.Columns.Append (P.Alias_Name);
                  elsif P.Expr.Kind = Column_Reference then
                     Results.Columns.Append (P.Expr.Name);
                  else
                     Results.Columns.Append (To_Unbounded_String ("EXPRESSION"));
                  end if;
               end loop;
            end if;

            for Key of Cmd.Sort loop
               Sort_Columns.Append (Find_Column (Table, Key.Name));
            end loop;
            if Cmd.Count_Only then
               declare
                  Count : Integer_Type := 0;
                  Row : Row_Type;
               begin
                  for R of Table.Rows loop
                     if Matches (R) then
                        Count := Count + 1;
                     end if;
                  end loop;
                  Row.Append (Make (Count));
                  Results.Rows.Append (Row);
               end;
               return;
            end if;
            for J in Table.Rows.First_Index .. Table.Rows.Last_Index loop
               declare
                  R : constant Row_Vectors.Constant_Reference_Type :=
                    Table.Rows.Constant_Reference (J);
               begin
                  if Matches (R) then
                     Selected.Append (J);
                  end if;
               end;
            end loop;
            if not Sort_Columns.Is_Empty then
               Sorting.Sort (Selected);
            end if;
            for J of Selected loop
               declare
                  R : constant Row_Vectors.Constant_Reference_Type :=
                    Table.Rows.Constant_Reference (J);
               begin
                  if Cmd.All_Columns then
                     if not Cmd.Distinct or else not Results.Rows.Contains (R) then
                        Results.Rows.Append (R);
                     end if;
                  else
                     declare
                        Row : Row_Type;
                     begin
                        for P of Cmd.Projections loop
                           Row.Append (Resolve (P.Expr, R));
                        end loop;
                        if not Cmd.Distinct or else not Results.Rows.Contains (Row) then
                           Results.Rows.Append (Row);
                        end if;
                     end;
                  end if;
               end;
            end loop;
         end Select_Data;

         procedure Update_Data is
            Candidate : Row_Vectors.Vector := Table.Rows;
            Key : constant Natural := Primary_Key (Table.Columns);
            Affected : Natural := 0;
         begin
            for J in Table.Rows.First_Index .. Table.Rows.Last_Index loop
               declare
                  Original : constant Row_Vectors.Constant_Reference_Type :=
                    Table.Rows.Constant_Reference (J);
               begin
                  if Matches (Original) then
                     declare
                        Row : constant Row_Vectors.Reference_Type :=
                          Candidate.Reference (J);
                     begin
                        Assign_Values (Row, Original);
                        Affected := Affected + 1;
                     end;
                  end if;
               end;
            end loop;
            -- Checked_Value validates every assigned column. An unchanged
            -- primary key cannot introduce a duplicate.
            if Affected /= 0 then
               if Key /= 0 and then Targets.Contains (Key) then
                  Validate_Rows (Table.Columns, Candidate);
               end if;
               Table.Rows.Move (Candidate);
            end if;
            Results.Affected := Affected;
         end Update_Data;

         procedure Delete_Data is
            Candidate : Row_Vectors.Vector;
            Affected : Natural := 0;
         begin
            -- Keep the live rows unchanged until all predicates succeed.
            for J in Table.Rows.First_Index .. Table.Rows.Last_Index loop
               declare
                  R : constant Row_Vectors.Constant_Reference_Type :=
                    Table.Rows.Constant_Reference (J);
               begin
                  if Matches (R) then
                     Affected := Affected + 1;
                  else
                     Candidate.Append (R);
                  end if;
               end;
            end loop;
            if Affected /= 0 then
               Table.Rows.Move (Candidate);
            end if;
            Results.Affected := Affected;
         end Delete_Data;

      begin
         -- Resolve identifiers even on empty tables and in unused predicate arms.
         for Node of Cmd.Conditions loop
            case Node.Kind is
               when Compare =>
                  Validate (Node.Left);
                  Validate (Node.Right);
                  if not Comparable (Kind_Of (Node.Left), Kind_Of (Node.Right)) then
                     raise Statement_Error with "Incompatible comparison";
                  end if;
               when Is_Null_Test | Is_Not_Null_Test => Validate (Node.Expr);
               when others => null;
            end case;
         end loop;
         case Cmd.Kind is
            when Insert_Row =>
               Prepare_Targets;
               declare
                  Row, Original : Row_Type;
               begin
                  for C of Table.Columns loop
                     Row.Append (Null_Value);
                  end loop;
                  Assign_Values (Row, Original);
                  -- Finish every SQL constraint check before appending
                  -- the complete row to the live table.
                  Validate_Insert (Table, Row);
                  Table.Rows.Append (Row);
               end;
               Results.Affected := 1;
            when Select_Rows =>
               Select_Data;
            when Update_Rows =>
               Prepare_Targets;
               Update_Data;
            when Delete_Rows =>
               Delete_Data;
            when others =>
               raise Program_Error with "Unexpected row command";
         end case;
      end Apply;

   begin
      Results := (others => <>);
      if Natural (Bindings.Length) /= Cmd.Parameter_Count then
         raise Statement_Error with "Binding count mismatch";
      end if;
      for B of Bindings loop
         if B.Kind = Unbound_Kind then
            raise Statement_Error with "Unbound SQL parameter";
         end if;
      end loop;
      if Cmd.Kind /= Create_Table and then Table_Index = 0 then
         raise Statement_Error with "Unknown table: " & To_String (Cmd.Table_Name);
      end if;
      case Cmd.Kind is
         when Create_Table | Drop_Table =>
            -- DDL is infrequent; stage the whole catalog as before.
            declare
               Candidate : Table_Vectors.Vector := Tables;
            begin
               if Cmd.Kind = Create_Table then
                  Create (Candidate, Cmd);
               else
                  Candidate.Delete (Table_Index);
               end if;
               Tables.Move (Candidate);
            end;
         when others =>
            -- Scoped reference: no table or unrelated database copies.
            -- No row reference survives a structural change of its vector.
            declare
               T : constant Table_Vectors.Reference_Type :=
                 Tables.Reference (Table_Index);
            begin
               Apply (T);
            end;
      end case;
   exception
      when Constraint_Error =>
         raise Statement_Error with "SQL value, size or index outside supported range";
   end Run;
end NATDB.Backend.Memory.Executor;
