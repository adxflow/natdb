with Ada.Calendar;
with Ada.Streams;

package body NATDB.Backend.Memory.Values is
   use type Ada.Calendar.Time;
   use type Ada.Streams.Stream_Element;
   use type Ada.Streams.Stream_Element_Offset;

   function Make (Item : Integer_Type) return Value_Type is
     ((Kind => Integer_Kind, I => Item));
   function Make (Item : Float_Type) return Value_Type is
   begin
      if not Item'Valid or else Item /= Item or else abs Item > Float_Type'Last then
         raise Statement_Error with "Non-finite floating point value";
      end if;
      return (Kind => Float_Kind, F => Item);
   end Make;
   function Make (Item : Decimal_Type) return Value_Type is
     ((Kind => Decimal_Kind, D => Item));
   function Make (Item : Boolean_Type) return Value_Type is
     ((Kind => Boolean_Kind, B => Item));
   function Make (Item : Text_Type) return Value_Type is
     ((Kind => Text_Kind, T => To_Unbounded_String (Item)));
   function Make (Item : Time_Type) return Value_Type is
     ((Kind => Time_Kind, Stamp => Item));
   function Make (Item : Binary_Type) return Value_Type is
      Result : Value_Type (Binary_Kind);
   begin
      for Byte of Item loop
         Result.Bytes.Append (Byte);
      end loop;
      return Result;
   end Make;

   function Number (Image : String) return Value_Type is
      Normalized : Unbounded_String;
      Dot : Natural := 0;
      Has_Exponent : Boolean := False;
   begin
      -- Ada numeric 'Value requires digits on both sides of the decimal
      -- point, whereas SQL also accepts .5, 1. and 1.e2.
      for J in Image'Range loop
         if Image (J) = '.' then
            if J = Image'First or else Image (J - 1) in '+' | '-' then
               Append (Normalized, '0');
            end if;
            Dot := J;
            Append (Normalized, '.');
            if J = Image'Last or else Image (J + 1) in 'e' | 'E' then
               Append (Normalized, '0');
            end if;
         else
            Append (Normalized, Image (J));
            if Image (J) in 'e' | 'E' then
               Has_Exponent := True;
            end if;
         end if;
      end loop;
      if Has_Exponent then
         return Make (Float_Type'Value (To_String (Normalized)));
      elsif Dot = 0 then
         return Make (Integer_Type'Value (Image));
      end if;
      -- Decimal literals must never silently round beyond the native scale.
      for J in Dot + 9 .. Image'Last loop
         if Image (J) /= '0' then
            raise Statement_Error with "Decimal literal exceeds scale 8";
         end if;
      end loop;
      return Make (Decimal_Type'Value (To_String (Normalized)));
   exception
      when Constraint_Error =>
         raise Statement_Error with "Numeric literal outside supported range";
   end Number;

   function Read_Integer (Item : Value_Type) return Integer_Type is
   begin
      if Item.Kind = Integer_Kind then
         return Item.I;
      end if;
      raise Statement_Error with "Expected integer";
   end Read_Integer;

   function Read_Float (Item : Value_Type) return Float_Type is
   begin
      case Item.Kind is
         when Float_Kind => return Item.F;
         when Integer_Kind => return Float_Type (Item.I);
         when others => raise Statement_Error with "Expected float";
      end case;
   end Read_Float;

   function Read_Decimal (Item : Value_Type) return Decimal_Type is
   begin
      case Item.Kind is
         when Decimal_Kind => return Item.D;
         when Integer_Kind => return Decimal_Type (Item.I);
         when others => raise Statement_Error with "Expected exact decimal";
      end case;
   exception
      when Constraint_Error => raise Statement_Error with "Decimal overflow";
   end Read_Decimal;

   function Read_Boolean (Item : Value_Type) return Boolean_Type is
   begin
      case Item.Kind is
         when Boolean_Kind => return Item.B;
         when Integer_Kind =>
            if Item.I in 0 .. 1 then
               return Item.I = 1;
            end if;
         when others => null;
      end case;
      raise Statement_Error with "Expected Boolean or integer 0/1";
   end Read_Boolean;

   function Read_Text (Item : Value_Type) return Text_Type is
   begin
      if Item.Kind = Text_Kind then
         return To_String (Item.T);
      end if;
      raise Statement_Error with "Expected text";
   end Read_Text;

   function Read_Time (Item : Value_Type) return Time_Type is
   begin
      if Item.Kind = Time_Kind then
         return Item.Stamp;
      end if;
      raise Statement_Error with "Expected timestamp";
   end Read_Time;

   function Read_Binary (Item : Value_Type) return Binary_Type is
   begin
      if Item.Kind /= Binary_Kind then
         raise Statement_Error with "Expected binary";
      end if;
      return Result : Binary_Type (1 .. Ada.Streams.Stream_Element_Offset (Item.Bytes.Length)) do
         for J in Result'Range loop
            Result (J) := Item.Bytes.Element (Positive (J));
         end loop;
      end return;
   end Read_Binary;

   function Assignable (Source : Value_Kind; Target : Data_Kind) return Boolean is
     (Source = Null_Kind or else Source = Target
      or else (Source = Integer_Kind and then Target in Float_Kind | Decimal_Kind | Boolean_Kind)
      or else (Source = Decimal_Kind and then Target = Float_Kind));

   function Comparable (Left, Right : Value_Kind) return Boolean is
     (Left = Null_Kind or else Right = Null_Kind or else Left = Right
      or else (Left = Integer_Kind and then Right in Decimal_Kind | Float_Kind | Boolean_Kind)
      or else (Right = Integer_Kind and then Left in Decimal_Kind | Float_Kind | Boolean_Kind));

   function Coerce (Item : Value_Type; Kind : Data_Kind) return Value_Type is
   begin
      if Item.Kind = Null_Kind or else Item.Kind = Kind then
         return Item;
      end if;
      case Kind is
         when Integer_Kind => return Make (Read_Integer (Item));
         when Float_Kind =>
            if Item.Kind = Decimal_Kind then
               return Make (Float_Type (Item.D));
            end if;
            return Make (Read_Float (Item));
         when Decimal_Kind => return Make (Read_Decimal (Item));
         when Boolean_Kind => return Make (Read_Boolean (Item));
         when Text_Kind | Time_Kind | Binary_Kind =>
            raise Statement_Error with "Incompatible column value";
      end case;
   end Coerce;

   function Compare_Values (Left, Right : Value_Type) return Integer is
      generic
         type T is private;
         with function "<" (A, B : T) return Boolean is <>;
         with function ">" (A, B : T) return Boolean is <>;
      function Order (A, B : T) return Integer;
      function Order (A, B : T) return Integer is
        (if A < B then -1 elsif A > B then 1 else 0);
      function Integers is new Order (Integer_Type);
      function Floats is new Order (Float_Type);
      function Decimals is new Order (Decimal_Type);
      function Bools is new Order (Boolean_Type);
      function Texts is new Order (Unbounded_String);
      function Times is new Order (Time_Type);

      function Integer_Decimal (I : Integer_Type; D : Decimal_Type) return Integer is
      begin
         -- Values outside the complete decimal domain compare without conversion.
         if I < Integer_Type (Decimal_Type'First) then
            return -1;
         elsif I > Integer_Type (Decimal_Type'Last) then
            return 1;
         end if;
         -- At the rounded endpoints conversion may overflow.
         begin
            return Decimals (Decimal_Type (I), D);
         exception
            when Constraint_Error => return (if I < 0 then -1 else 1);
         end;
      end Integer_Decimal;
   begin
      if Left.Kind /= Right.Kind then
         if Left.Kind = Integer_Kind and then Right.Kind = Decimal_Kind then
            return Integer_Decimal (Left.I, Right.D);
         elsif Left.Kind = Decimal_Kind and then Right.Kind = Integer_Kind then
            return -Integer_Decimal (Right.I, Left.D);
         elsif Left.Kind = Float_Kind and then Right.Kind = Integer_Kind then
            return Floats (Left.F, Float_Type (Right.I));
         elsif Left.Kind = Integer_Kind and then Right.Kind = Float_Kind then
            return Floats (Float_Type (Left.I), Right.F);
         elsif Left.Kind = Boolean_Kind and then Right.Kind = Integer_Kind then
            return Bools (Left.B, Read_Boolean (Right));
         elsif Left.Kind = Integer_Kind and then Right.Kind = Boolean_Kind then
            return Bools (Read_Boolean (Left), Right.B);
         end if;
         raise Statement_Error with "Incompatible comparison";
      end if;
      case Left.Kind is
         when Integer_Kind => return Integers (Left.I, Right.I);
         when Float_Kind   => return Floats (Left.F, Right.F);
         when Decimal_Kind => return Decimals (Left.D, Right.D);
         when Boolean_Kind => return Bools (Left.B, Right.B);
         when Text_Kind    => return Texts (Left.T, Right.T);
         when Time_Kind    => return Times (Left.Stamp, Right.Stamp);
         when Binary_Kind =>
            for J in 1 .. Natural'Min (Natural (Left.Bytes.Length), Natural (Right.Bytes.Length)) loop
               if Left.Bytes.Element (J) < Right.Bytes.Element (J) then
                  return -1;
               elsif Left.Bytes.Element (J) > Right.Bytes.Element (J) then
                  return 1;
               end if;
            end loop;
            return Integers (Integer_Type (Left.Bytes.Length), Integer_Type (Right.Bytes.Length));
         when others => raise Statement_Error with "NULL or unbound ordering";
      end case;
   end Compare_Values;

   function Test (Left, Right : Value_Type; Op : Comparison) return Truth_Type is
      C : Integer;
      Matches : Boolean;
   begin
      if Left.Kind = Null_Kind or else Right.Kind = Null_Kind then
         return Unknown_Value;
      end if;
      C := Compare_Values (Left, Right);
      Matches := (case Op is
         when Equal => C = 0, when Not_Equal => C /= 0,
         when Less => C < 0, when Less_Equal => C <= 0,
         when Greater => C > 0, when Greater_Equal => C >= 0);
      return (if Matches then True_Value else False_Value);
   end Test;

   function SQL_Not (Item : Truth_Type) return Truth_Type is
     (case Item is when False_Value => True_Value, when True_Value => False_Value,
        when Unknown_Value => Unknown_Value);
   function SQL_And (Left, Right : Truth_Type) return Truth_Type is
     (if Left = False_Value or else Right = False_Value then False_Value
      elsif Left = Unknown_Value or else Right = Unknown_Value then Unknown_Value
      else True_Value);
   function SQL_Or (Left, Right : Truth_Type) return Truth_Type is
     (if Left = True_Value or else Right = True_Value then True_Value
      elsif Left = Unknown_Value or else Right = Unknown_Value then Unknown_Value
      else False_Value);
end NATDB.Backend.Memory.Values;
