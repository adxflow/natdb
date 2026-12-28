with NATDB.Backend.Memory.Values;

package body NATDB.Backend.Memory.Storage is
   function Find_Table (Tables : Table_Vectors.Vector; Name : Unbounded_String)
      return Natural is
   begin
      for J in Tables.First_Index .. Tables.Last_Index loop
         if Tables.Element (J).Name = Name then
            return J;
         end if;
      end loop;
      return 0;
   end Find_Table;

   function Find_Column (Table : Table_Type; Name : Unbounded_String)
      return Positive is
   begin
      for J in Table.Columns.First_Index .. Table.Columns.Last_Index loop
         if Table.Columns.Element (J).Name = Name then
            return J;
         end if;
      end loop;
      raise Statement_Error with "Unknown column: " & To_String (Name);
   end Find_Column;

   procedure Create (Tables : in out Table_Vectors.Vector; Cmd : Command_Type) is
      Table : Table_Type;
      Primary_Keys : Natural := 0;
   begin
      if Find_Table (Tables, Cmd.Table_Name) /= 0 then
         raise Statement_Error with "Table already exists: " & To_String (Cmd.Table_Name);
      end if;
      Table.Name := Cmd.Table_Name;
      Table.Columns := Cmd.Columns;
      for J in Table.Columns.First_Index .. Table.Columns.Last_Index loop
         declare
            C : constant Column_Type := Table.Columns.Element (J);
         begin
            for K in Table.Columns.First_Index .. J - 1 loop
               if Table.Columns.Element (K).Name = C.Name then
                  raise Statement_Error with "Duplicate column: " & To_String (C.Name);
               end if;
            end loop;
            if C.Primary_Key then
               Primary_Keys := Primary_Keys + 1;
            end if;
         end;
      end loop;
      if Primary_Keys > 1 then
         raise Statement_Error with "Only one inline PRIMARY KEY is supported";
      end if;
      Tables.Append (Table);
   end Create;

   function Checked_Value (Column : Column_Type; Item : Value_Type) return Value_Type is
      V : constant Value_Type := Values.Coerce (Item, Column.Kind);
   begin
      if V.Kind = Null_Kind then
         if Column.Required then
            raise Statement_Error with "NULL in required column: " & To_String (Column.Name);
         end if;
      elsif V.Kind = Text_Kind and then Column.Max_Bytes /= 0
        and then Length (V.T) > Column.Max_Bytes
      then
         raise Statement_Error with "Character value exceeds column length: " & To_String (Column.Name);
      end if;
      return V;
   end Checked_Value;

   procedure Validate_Rows (Table : Table_Type; From_Row : Positive := 1) is
      Key : Natural := 0;
   begin
      for J in Table.Columns.First_Index .. Table.Columns.Last_Index loop
         if Table.Columns.Element (J).Primary_Key then
            Key := J;
            exit;
         end if;
      end loop;
      for J in From_Row .. Table.Rows.Last_Index loop
         declare
            Row : constant Row_Type := Table.Rows.Element (J);
         begin
            for K in Table.Columns.First_Index .. Table.Columns.Last_Index loop
               if Table.Columns.Element (K).Required and then Row.Element (K).Kind = Null_Kind then
                  raise Statement_Error with "NULL in required column";
               end if;
            end loop;
            if Key /= 0 then
               for K in Table.Rows.First_Index .. J - 1 loop
                  if Values.Compare_Values (Row.Element (Key),
                      Table.Rows.Element (K).Element (Key)) = 0
                  then
                     raise Statement_Error with "Duplicate primary key";
                  end if;
               end loop;
            end if;
         end;
      end loop;
   end Validate_Rows;
end NATDB.Backend.Memory.Storage;
