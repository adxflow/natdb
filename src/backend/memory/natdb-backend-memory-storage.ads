private package NATDB.Backend.Memory.Storage is
   function Find_Table (Tables : Table_Vectors.Vector; Name : Unbounded_String)
      return Natural;
   function Find_Column (Table : Table_Type; Name : Unbounded_String)
      return Positive;
   procedure Create (Tables : in out Table_Vectors.Vector; Cmd : Command_Type);
   function Checked_Value (Column : Column_Type; Item : Value_Type) return Value_Type;
   function Primary_Key (Columns : Column_Vectors.Vector) return Natural;
   procedure Validate_Insert (Table : Table_Type; Row : Row_Type);
   procedure Validate_Rows
     (Columns : Column_Vectors.Vector; Rows : Row_Vectors.Vector);
end NATDB.Backend.Memory.Storage;
