private package NATDB.Backend.Memory.Storage is
   function Find_Table (Tables : Table_Vectors.Vector; Name : Unbounded_String)
      return Natural;
   function Find_Column (Table : Table_Type; Name : Unbounded_String)
      return Positive;
   procedure Create (Tables : in out Table_Vectors.Vector; Cmd : Command_Type);
   function Checked_Value (Column : Column_Type; Item : Value_Type) return Value_Type;
   procedure Validate_Rows (Table : Table_Type; From_Row : Positive := 1);
end NATDB.Backend.Memory.Storage;
