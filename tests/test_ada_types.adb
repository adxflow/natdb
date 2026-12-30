with Ada.Calendar;
with Ada.Calendar.Formatting;
with Ada.Streams;
with Ada.Text_IO; use Ada.Text_IO;
with NATDB.Connections; use NATDB.Connections;
with NATDB.Selected;
with Test_Type_Schema;

procedure Test_Ada_Types is
   use type Ada.Calendar.Time;
   use type Ada.Streams.Stream_Element_Array;
   use type Ada.Streams.Stream_Element_Offset;

   DB : NATDB.Selected.Database_Type;
   Count : Integer_Type := 0;

   -- Test absolute UTC times, including fractional seconds and leap dates.
   Epoch : constant Time_Type :=
     Ada.Calendar.Formatting.Time_Of (1970, 1, 2, 0, 0, 0, Time_Zone => 0);
   Leap_Day : constant Time_Type :=
     Ada.Calendar.Formatting.Time_Of (2000, 2, 29, 23, 59, 59, Time_Zone => 0);
   Fractional : constant Time_Type :=
     Ada.Calendar.Formatting.Time_Of
       (2026, 12, 28, 12, 34, 56, 0.123456, Time_Zone => 0);
   Future : constant Time_Type :=
     Ada.Calendar.Formatting.Time_Of (2040, 1, 1, 0, 0, 0, Time_Zone => 0);

   Empty_Blob : constant Binary_Type (1 .. 0) := (others => 0);
   Zero_Blob : constant Binary_Type (1 .. 1) := (others => 0);
   All_Bytes : Binary_Type (0 .. 255);
   Long_Blob : Binary_Type (10 .. 4105);
   Unicode : constant Text_Type :=
     "Gr" & Character'Val (195) & Character'Val (188)
     & Character'Val (195) & Character'Val (159) & "e";

   procedure Check (OK : Boolean; Message : String) is
   begin
      if not OK then
         raise Program_Error with Message;
      end if;
   end Check;

   function Equal_Float (Actual, Expected : Float_Type) return Boolean is
   begin
      -- A native double can have fewer significant bits than Ada's
      -- Long_Long_Float. Require exact zero and a tight relative tolerance.
      if Expected = 0.0 then
         return Actual = 0.0;
      end if;
      return abs (Actual - Expected) <= abs Expected * 1.0E-14;
   end Equal_Float;

   procedure Exercise (Connection : in out Connection_Type'Class) is
   begin
      Connection.Execute (Test_Type_Schema.Create_SQL);

      declare
         Insert_Stmt : Statement_Type'Class :=
           Connection.Prepare ("INSERT INTO natdb_ada_types "
                               & "(id, i_val, r_val, t_val, ts_val, bin_val, d_val, b_val) "
                               & "VALUES (?, ?, ?, ?, ?, ?, ?, ?)");
         Query : Statement_Type'Class :=
           Connection.Prepare ("SELECT i_val, r_val, t_val, ts_val, bin_val, d_val, b_val "
                               & "FROM natdb_ada_types WHERE id = ?");

         procedure Round_Trip
           (Label : String;
            I : Integer_Type;
            R : Float_Type;
            T : Text_Type;
            TS : Time_Type;
            Bin : Binary_Type;
            D : Decimal_Type;
            B : Boolean_Type) is
            Blob_Copy : Binary_Type (Bin'Range) := Bin;
         begin
            Count := Count + 1;
            Insert_Stmt.Set (1, Count);
            Insert_Stmt.Set (2, I);
            Insert_Stmt.Set (3, R);
            Insert_Stmt.Set (4, T);
            Insert_Stmt.Set (5, TS);
            Insert_Stmt.Set (6, Blob_Copy);
            Insert_Stmt.Set (7, D);
            Insert_Stmt.Set (8, B);

            -- The driver owns the bound bytes; changing a caller's binary
            -- buffer before Execute must not change the stored value.
            Blob_Copy := (others => 16#55#);

            Insert_Stmt.Execute;
            Check (Insert_Stmt.Affected_Rows = 1, Label & ": insert count");
            Insert_Stmt.Reset;

            Query.Set (1, Count);
            Query.Execute;
            Check (Query.Next, Label & ": missing row");
            Check (Query.Column_Count = 7, Label & ": column count");
            for Column in 1 .. 7 loop
               Check (not Query.Is_Null (Column), Label & ": unexpected NULL");
            end loop;

            Check (Integer_Type'(Query.Get (1)) = I, Label & ": Integer_Type");
            Check (Equal_Float (Float_Type'(Query.Get (2)), R), Label & ": Float_Type");
            Check (Text_Type'(Query.Get (3)) = T, Label & ": Text_Type");
            Check (Time_Type'(Query.Get (4)) = TS, Label & ": Time_Type");
            Check (Binary_Type'(Query.Get (5)) = Bin, Label & ": Binary_Type");
            Check (Decimal_Type'(Query.Get (6)) = D, Label & ": Decimal_Type");
            Check (Boolean_Type'(Query.Get (7)) = B, Label & ": Boolean_Type");

            -- Boolean_Type is the native Boolean subtype, not truthiness:
            -- integers other than 0 and 1 must not convert to Boolean.
            if I not in 0 .. 1 then
               begin
                  Check (not Boolean_Type'(Query.Get (1)), "Invalid Boolean_Type accepted");
                  raise Program_Error with "Invalid Boolean_Type accepted";
               exception
                  when Statement_Error => null;
               end;
            end if;

            Check (not Query.Next, Label & ": extra row");
            Query.Reset;
         end Round_Trip;

         procedure Expect_Null_Rejection (Column : Column_Index) is
         begin
            -- Each qualified expression selects a different Get overload.
            case Column is
               when 1 =>
                  Check (Integer_Type'(Query.Get (Column)) = 0, "NULL integer accepted");
               when 2 =>
                  Check (Float_Type'(Query.Get (Column)) = 0.0, "NULL real accepted");
               when 3 =>
                  Check (Text_Type'(Query.Get (Column)) = "", "NULL text accepted");
               when 4 =>
                  Check (Time_Type'(Query.Get (Column)) = Epoch, "NULL time accepted");
               when 5 =>
                  Check (Binary_Type'(Query.Get (Column)) = Empty_Blob, "NULL binary accepted");
               when 6 =>
                  Check (Decimal_Type'(Query.Get (Column)) = 0.0, "NULL decimal accepted");
               when 7 =>
                  Check (not Boolean_Type'(Query.Get (Column)), "NULL Boolean accepted");
               when others =>
                  raise Program_Error with "Invalid test column";
            end case;
            raise Program_Error with "Typed Get accepted SQL NULL";
         exception
            when Statement_Error => null;
         end Expect_Null_Rejection;

      begin
         Round_Trip ("zero and empty",
                     0, 0.0, "", Epoch, Empty_Blob, 0.0, False);
         Round_Trip ("positive",
                     42, 1.25, "positive", Fractional, All_Bytes, 1250.90, True);
         Round_Trip ("negative",
                     -42, -0.125, "negative", Leap_Day, Zero_Blob, -1250.90, False);
         Round_Trip ("minimum integer and decimal",
                     Integer_Type'First, -1.0E100, Unicode,
                     Future, Long_Blob, Decimal_Type'First, True);
         Round_Trip ("maximum integer and decimal",
                     Integer_Type'Last, 1.0E100, "maximum",
                     Epoch, All_Bytes, Decimal_Type'Last, False);
         Round_Trip ("small positive values",
                     1, 1.0E-100, "small positive", Fractional,
                     Zero_Blob, 0.000_000_01, True);
         Round_Trip ("small negative values",
                     -1, -1.0E-100, "small negative", Leap_Day,
                     All_Bytes, -0.000_000_01, False);
         Round_Trip ("fraction and precision",
                     1234567890, 0.1, "O'Connor " & Unicode,
                     Future, Long_Blob, 1234567890.12345678, True);

         -- Every column that accepts a typed Set also accepts Set_Null;
         -- all seven typed getters must reject that NULL instead of
         -- implicitly returning a zero, false or empty value.
         Count := Count + 1;
         Insert_Stmt.Set (1, Count);
         for Index in 2 .. 8 loop
            Insert_Stmt.Set_Null (Index);
         end loop;
         Insert_Stmt.Execute;
         Check (Insert_Stmt.Affected_Rows = 1, "NULL insert count");

         Query.Set (1, Count);
         Query.Execute;
         Check (Query.Next, "NULL row missing");
         for Column in 1 .. 7 loop
            Check (Query.Is_Null (Column), "column must contain SQL NULL");
            Expect_Null_Rejection (Column);
         end loop;
         Check (not Query.Next, "NULL extra row");
      end;

      Connection.Execute ("DROP TABLE natdb_ada_types");
   end Exercise;
begin
   for Index in All_Bytes'Range loop
      All_Bytes (Index) := Ada.Streams.Stream_Element (Index);
   end loop;
   for Index in Long_Blob'Range loop
      Long_Blob (Index) := Ada.Streams.Stream_Element (Index mod 256);
   end loop;

   DB.Open;
   Exercise (DB);
   DB.Close;
   Put_Line ("Selected database Ada type round-trip tests passed:"
             & Integer_Type'Image (Count) & " rows; all Set/Get overloads");
end Test_Ada_Types;
