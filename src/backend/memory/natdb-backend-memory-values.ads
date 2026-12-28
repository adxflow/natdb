private package NATDB.Backend.Memory.Values is
   type Truth_Type is (False_Value, True_Value, Unknown_Value);
   function Make (Item : Integer_Type) return Value_Type;
   function Make (Item : Float_Type) return Value_Type;
   function Make (Item : Decimal_Type) return Value_Type;
   function Make (Item : Boolean_Type) return Value_Type;
   function Make (Item : Text_Type) return Value_Type;
   function Make (Item : Time_Type) return Value_Type;
   function Make (Item : Binary_Type) return Value_Type;
   function Number (Image : String) return Value_Type;

   function Assignable (Source : Value_Kind; Target : Data_Kind) return Boolean;
   function Comparable (Left, Right : Value_Kind) return Boolean;
   function Coerce (Item : Value_Type; Kind : Data_Kind) return Value_Type;
   function Read_Integer (Item : Value_Type) return Integer_Type;
   function Read_Float (Item : Value_Type) return Float_Type;
   function Read_Decimal (Item : Value_Type) return Decimal_Type;
   function Read_Boolean (Item : Value_Type) return Boolean_Type;
   function Read_Text (Item : Value_Type) return Text_Type;
   function Read_Time (Item : Value_Type) return Time_Type;
   function Read_Binary (Item : Value_Type) return Binary_Type;

   -- Total ordering for non-NULL comparable values. Incompatible types fail.
   function Compare_Values (Left, Right : Value_Type) return Integer;
   function Test (Left, Right : Value_Type; Op : Comparison) return Truth_Type;
   function SQL_Not (Item : Truth_Type) return Truth_Type;
   function SQL_And (Left, Right : Truth_Type) return Truth_Type;
   function SQL_Or (Left, Right : Truth_Type) return Truth_Type;
end NATDB.Backend.Memory.Values;
