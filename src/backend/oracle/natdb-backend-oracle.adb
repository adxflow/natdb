with Ada.Calendar;
with Ada.Streams;
with Ada.Calendar.Formatting;
with Ada.Environment_Variables;
with Ada.Strings;
with Ada.Strings.Fixed;
with Interfaces;
with Interfaces.C;
with Interfaces.C.Strings;

package body NATDB.Backend.Oracle is
   package C renames Interfaces.C;
   package CS renames Interfaces.C.Strings;
   package F renames Ada.Calendar.Formatting;
   package Env renames Ada.Environment_Variables;
   use type C.int;
   use type C.unsigned_long;
   use type C.unsigned;
   use type CS.chars_ptr;
   use type Interfaces.Unsigned_64;
   use type System.Address;
   use type Ada.Calendar.Time;
   use type Ada.Streams.Stream_Element_Offset;

   Null_Address : constant System.Address := System.Null_Address;

   -- Only the native adapter sees OCI handles and descriptors.
   function Native_Open
     (Host, User, Password, Service : System.Address;
      Port : C.unsigned; Error : System.Address) return System.Address
     with Import, Convention => C, External_Name => "natdb_oracle_open";
   function Native_Close (DB : System.Address) return C.int
     with Import, Convention => C, External_Name => "natdb_oracle_close";
   procedure Native_Abandon (DB : System.Address)
     with Import, Convention => C, External_Name => "natdb_oracle_abandon";
   function Native_DB_Error (DB : System.Address) return CS.chars_ptr
     with Import, Convention => C, External_Name => "natdb_oracle_db_error";
   function Native_Stmt_Error (Stmt : System.Address) return CS.chars_ptr
     with Import, Convention => C, External_Name => "natdb_oracle_stmt_error";
   function Native_Query
     (DB, SQL : System.Address; Length : C.unsigned_long) return C.int
     with Import, Convention => C, External_Name => "natdb_oracle_query";
   function Native_Prepare
     (DB, SQL : System.Address; Length : C.unsigned_long) return System.Address
     with Import, Convention => C, External_Name => "natdb_oracle_prepare";
   procedure Native_Stmt_Close (Stmt : System.Address)
     with Import, Convention => C, External_Name => "natdb_oracle_stmt_close";
   function Native_Alive (Stmt : System.Address) return C.int
     with Import, Convention => C, External_Name => "natdb_oracle_stmt_alive";
   function Native_Parameter_Count (Stmt : System.Address) return C.unsigned_long
     with Import, Convention => C, External_Name => "natdb_oracle_param_count";
   function Native_Column_Count (Stmt : System.Address) return C.unsigned
     with Import, Convention => C, External_Name => "natdb_oracle_column_count";
   function Native_Bind_Integer
     (Stmt : System.Address; Index : C.unsigned_long; Value : Interfaces.Integer_64)
      return C.int
     with Import, Convention => C, External_Name => "natdb_oracle_bind_integer";
   function Native_Bind_Real
     (Stmt : System.Address; Index : C.unsigned_long; Value : C.double) return C.int
     with Import, Convention => C, External_Name => "natdb_oracle_bind_real";
   function Native_Bind_Text
     (Stmt : System.Address; Index : C.unsigned_long; Value : System.Address;
      Length : C.unsigned_long) return C.int
     with Import, Convention => C, External_Name => "natdb_oracle_bind_text";
   function Native_Bind_Timestamp
     (Stmt : System.Address; Index : C.unsigned_long;
      Year, Month, Day, Hour, Minute, Second : C.int;
      Nanoseconds : C.unsigned) return C.int
     with Import, Convention => C, External_Name => "natdb_oracle_bind_timestamp";
   function Native_Bind_Decimal
     (Stmt : System.Address; Index : C.unsigned_long; Value : System.Address;
      Length : C.unsigned_long) return C.int
     with Import, Convention => C, External_Name => "natdb_oracle_bind_decimal";
   function Native_Begin (DB : System.Address) return C.int
     with Import, Convention => C, External_Name => "natdb_oracle_begin";
   function Native_Commit (DB : System.Address) return C.int
     with Import, Convention => C, External_Name => "natdb_oracle_commit";
   function Native_Rollback (DB : System.Address) return C.int
     with Import, Convention => C, External_Name => "natdb_oracle_rollback";
   function Native_Bind_Binary
     (Stmt : System.Address; Index : C.unsigned_long; Value : System.Address;
      Length : C.unsigned_long) return C.int
     with Import, Convention => C, External_Name => "natdb_oracle_bind_binary";
   function Native_Bind_Null
     (Stmt : System.Address; Index : C.unsigned_long) return C.int
     with Import, Convention => C, External_Name => "natdb_oracle_bind_null";
   function Native_All_Bound (Stmt : System.Address) return C.int
     with Import, Convention => C, External_Name => "natdb_oracle_all_bound";
   function Native_Execute (Stmt : System.Address) return C.int
     with Import, Convention => C, External_Name => "natdb_oracle_stmt_execute";
   function Native_Next (Stmt : System.Address) return C.int
     with Import, Convention => C, External_Name => "natdb_oracle_stmt_next";
   function Native_Reset (Stmt : System.Address) return C.int
     with Import, Convention => C, External_Name => "natdb_oracle_stmt_reset";
   function Native_Affected_Rows (Stmt : System.Address) return Interfaces.Unsigned_64
     with Import, Convention => C, External_Name => "natdb_oracle_affected_rows";
   function Native_Column_Name
     (Stmt : System.Address; Column : C.unsigned) return CS.chars_ptr
     with Import, Convention => C, External_Name => "natdb_oracle_column_name";
   function Native_Kind (Stmt : System.Address; Column : C.unsigned) return C.int
     with Import, Convention => C, External_Name => "natdb_oracle_column_kind";
   function Native_Read_Integer
     (Stmt : System.Address; Column : C.unsigned; Value : access Interfaces.Integer_64)
      return C.int
     with Import, Convention => C, External_Name => "natdb_oracle_read_integer";
   function Native_Read_Real
     (Stmt : System.Address; Column : C.unsigned; Value : access C.double)
      return C.int
     with Import, Convention => C, External_Name => "natdb_oracle_read_real";
   function Native_Length (Stmt : System.Address; Column : C.unsigned)
      return C.unsigned_long
     with Import, Convention => C, External_Name => "natdb_oracle_column_length";
   function Native_Read
     (Stmt : System.Address; Column : C.unsigned; Buffer : System.Address;
      Length : C.unsigned_long) return C.int
     with Import, Convention => C, External_Name => "natdb_oracle_read_column";

   Null_Code      : constant C.int := 0;
   Integer_Code   : constant C.int := 1;
   Real_Code      : constant C.int := 2;
   Decimal_Code   : constant C.int := 3;
   Text_Code      : constant C.int := 4;
   Timestamp_Code : constant C.int := 5;
   Binary_Code    : constant C.int := 6;

   function Message (Value : CS.chars_ptr; Operation : String) return String is
   begin
      if Value = CS.Null_Ptr then
         return "Oracle " & Operation & " failed";
      end if;
      return "Oracle " & Operation & ": " & CS.Value (Value);
   end Message;

   procedure Check (Stmt : Oracle_Statement; Code : C.int; Operation : String) is
   begin
      if Code /= 0 then
         raise Database_Error with Message (Native_Stmt_Error (Stmt.Handle), Operation);
      end if;
   end Check;

   procedure Check_SQL (SQL : String) is
   begin
      if SQL'Length = 0 then
         raise Statement_Error with "Empty SQL statement";
      end if;
      for Ch of SQL loop
         if Ch = Character'Val (0) then
            raise Statement_Error with "NUL in SQL statement";
         end if;
      end loop;
   end Check_SQL;

   procedure Require_Open (DB : Oracle_Type) is
   begin
      if not DB.Is_Open then
         raise Connection_Error with "Connection is closed";
      end if;
   end Require_Open;

   procedure Require_Statement (Stmt : Oracle_Statement) is
   begin
      if Stmt.Handle = Null_Address or else Native_Alive (Stmt.Handle) = 0 then
         raise Statement_Error with "Statement or connection is closed";
      end if;
   end Require_Statement;

   function Parameter
     (Stmt : Oracle_Statement; Index : Parameter_Index) return C.unsigned_long is
   begin
      Require_Statement (Stmt);
      if Stmt.State /= Ready then
         raise Statement_Error with "Reset the statement before binding";
      end if;
      if C.unsigned_long (Index) > Native_Parameter_Count (Stmt.Handle) then
         raise Statement_Error with "Parameter index out of range";
      end if;
      return C.unsigned_long (Index - 1);
   end Parameter;

   function Column_Number
     (Stmt : Oracle_Statement; Column : Column_Index) return C.unsigned is
   begin
      Require_Statement (Stmt);
      if Column > Stmt.Column_Count then
         raise Statement_Error with "Column index out of range";
      end if;
      return C.unsigned (Column - 1);
   end Column_Number;

   function Kind (Stmt : Oracle_Statement; Column : Column_Index) return C.int is
      Index : constant C.unsigned := Column_Number (Stmt, Column);
   begin
      if Stmt.State /= At_Row then
         raise Statement_Error with "No current result row";
      end if;
      return Native_Kind (Stmt.Handle, Index);
   end Kind;

   procedure Require_Kind
     (Stmt : Oracle_Statement; Column : Column_Index; Expected : C.int) is
   begin
      if Kind (Stmt, Column) /= Expected then
         raise Statement_Error with "NULL or incompatible result type";
      end if;
   end Require_Kind;

   function Length (Stmt : Oracle_Statement; Column : C.unsigned) return Natural is
      N : constant C.unsigned_long := Native_Length (Stmt.Handle, Column);
   begin
      -- Reserve one extra byte for clients that append a string terminator.
      if N >= C.unsigned_long (Natural'Last) then
         raise Statement_Error with "Result value exceeds Ada array range";
      end if;
      return Natural (N);
   end Length;

   function Raw_Text (Stmt : Oracle_Statement; Column : Column_Index) return String is
      Index : constant C.unsigned := Column_Number (Stmt, Column);
      N : constant Natural := Length (Stmt, Index);
      Buffer : aliased String (1 .. N + 1) := (others => ASCII.NUL);
   begin
      if N = 0 then
         return "";
      end if;
      Check (Stmt, Native_Read (Stmt.Handle, Index, Buffer'Address,
             C.unsigned_long (Buffer'Length)), "read column");
      return Buffer (1 .. N);
   end Raw_Text;

   overriding function Is_Open (DB : Oracle_Type) return Boolean is
     (DB.Handle /= Null_Address);

   procedure Open
     (DB : in out Oracle_Type; Host, User, Password, Service : String;
      Port : Positive := 1521) is
      H : aliased constant C.char_array := C.To_C (Host);
      U : aliased constant C.char_array := C.To_C (User);
      P : aliased constant C.char_array := C.To_C (Password);
      D : aliased constant C.char_array := C.To_C (Service);
      Error : aliased C.char_array (0 .. 511) := (others => C.nul);

      procedure Check_Option (Value : String) is
      begin
         for Ch of Value loop
            if Ch = ASCII.NUL then
               raise Connection_Error with "NUL in Oracle connection option";
            end if;
         end loop;
      end Check_Option;
   begin
      if DB.Is_Open then
         raise Connection_Error with "Connection already open";
      end if;
      if Host = "" or else User = "" or else Service = "" or else Port > 65535 then
         raise Connection_Error with "Invalid Oracle connection options";
      end if;
      Check_Option (Host);
      Check_Option (User);
      Check_Option (Password);
      Check_Option (Service);
      DB.Handle := Native_Open (H'Address, U'Address, P'Address, D'Address,
                                C.unsigned (Port), Error'Address);
      if DB.Handle = Null_Address then
         raise Connection_Error with "Oracle open: " & C.To_Ada (Error);
      end if;
   end Open;

   overriding procedure Open (DB : in out Oracle_Type) is
      Port : Positive;
   begin
      begin
         Port := Positive'Value (Env.Value ("NATDB_ORACLE_PORT", "1521"));
      exception
         when Constraint_Error =>
            raise Connection_Error with "Invalid NATDB_ORACLE_PORT";
      end;
      DB.Open (Host => Env.Value ("NATDB_ORACLE_HOST", "127.0.0.1"),
               User => Env.Value ("NATDB_ORACLE_USER", "natdb"),
               Password => Env.Value ("NATDB_ORACLE_PASSWORD", ""),
               Service => Env.Value ("NATDB_ORACLE_SERVICE", "FREEPDB1"),
               Port => Port);
   end Open;

   overriding procedure Close (DB : in out Oracle_Type) is
   begin
      if DB.Is_Open then
         if Native_Close (DB.Handle) /= 0 then
            raise Connection_Error with Message (Native_DB_Error (DB.Handle), "close");
         end if;
         DB.Handle := Null_Address;
      end if;
   end Close;

   overriding procedure Finalize (DB : in out Oracle_Type) is
   begin
      if DB.Is_Open then
         Native_Abandon (DB.Handle);
         DB.Handle := Null_Address;
      end if;
   end Finalize;

   overriding procedure Execute (DB : in out Oracle_Type; SQL : String) is
      Buffer : aliased constant C.char_array := C.To_C (SQL);
   begin
      Require_Open (DB);
      Check_SQL (SQL);
      if Native_Query (DB.Handle, Buffer'Address, C.unsigned_long (SQL'Length)) /= 0 then
         raise Database_Error with Message (Native_DB_Error (DB.Handle), "execute");
      end if;
   end Execute;

   overriding function Prepare (DB : in out Oracle_Type; SQL : String)
      return Statement_Type'Class is
      Buffer : aliased constant C.char_array := C.To_C (SQL);
   begin
      Require_Open (DB);
      Check_SQL (SQL);
      return S : Oracle_Statement do
         S.Handle := Native_Prepare (DB.Handle, Buffer'Address,
                                     C.unsigned_long (SQL'Length));
         if S.Handle = Null_Address then
            raise Database_Error with Message (Native_DB_Error (DB.Handle), "prepare");
         end if;
         S.State := Ready;
      end return;
   end Prepare;

   overriding procedure Begin_Transaction (DB : in out Oracle_Type) is
   begin
      Require_Open (DB);
      if Native_Begin (DB.Handle) /= 0 then
         raise Connection_Error with Message (Native_DB_Error (DB.Handle), "begin");
      end if;
   end Begin_Transaction;

   overriding procedure Commit (DB : in out Oracle_Type) is
   begin
      Require_Open (DB);
      if Native_Commit (DB.Handle) /= 0 then
         raise Database_Error with Message (Native_DB_Error (DB.Handle), "commit");
      end if;
   end Commit;

   overriding procedure Rollback (DB : in out Oracle_Type) is
   begin
      Require_Open (DB);
      if Native_Rollback (DB.Handle) /= 0 then
         raise Database_Error with Message (Native_DB_Error (DB.Handle), "rollback");
      end if;
   end Rollback;

   overriding procedure Execute (Stmt : in out Oracle_Statement) is
      Rows : Interfaces.Unsigned_64;
      Code : C.int;
   begin
      Require_Statement (Stmt);
      if Stmt.State /= Ready then
         raise Statement_Error with "Reset the statement before executing";
      end if;
      if Native_All_Bound (Stmt.Handle) = 0 then
         raise Statement_Error with "Not all parameters are bound";
      end if;
      Code := Native_Execute (Stmt.Handle);
      if Code /= 0 then
         Stmt.State := Failed;
         Check (Stmt, Code, "execute");
      end if;
      if Stmt.Column_Count = 0 then
         Rows := Native_Affected_Rows (Stmt.Handle);
         if Rows > Interfaces.Unsigned_64 (Natural'Last) then
            Stmt.State := Failed;
            raise Statement_Error with "Affected row count exceeds Natural";
         end if;
         Stmt.Count := Natural (Rows);
         Stmt.State := Exhausted;
      else
         Stmt.State := Running;
      end if;
   end Execute;

   overriding function Next (Stmt : in out Oracle_Statement) return Boolean is
      Code : C.int;
   begin
      Require_Statement (Stmt);
      case Stmt.State is
         when Exhausted =>
            return False;
         when Running | At_Row =>
            Code := Native_Next (Stmt.Handle);
            case Code is
               when 1 =>
                  Stmt.State := At_Row;
                  return True;
               when 0 =>
                  Stmt.State := Exhausted;
                  return False;
               when others =>
                  Stmt.State := Failed;
                  Check (Stmt, Code, "fetch");
                  return False;
            end case;
         when others =>
            raise Statement_Error with "Execute the statement before fetching";
      end case;
   end Next;

   overriding procedure Reset (Stmt : in out Oracle_Statement) is
   begin
      Require_Statement (Stmt);
      Stmt.State := Failed;
      Check (Stmt, Native_Reset (Stmt.Handle), "reset");
      Stmt.State := Ready;
      Stmt.Count := 0;
   end Reset;

   overriding procedure Close (Stmt : in out Oracle_Statement) is
   begin
      if Stmt.Handle /= Null_Address then
         Native_Stmt_Close (Stmt.Handle);
         Stmt.Handle := Null_Address;
      end if;
      Stmt.State := Closed;
      Stmt.Count := 0;
   end Close;

   overriding procedure Finalize (Stmt : in out Oracle_Statement) is
   begin
      Stmt.Close;
   end Finalize;

   overriding procedure Set
     (Stmt : in out Oracle_Statement; Index : Parameter_Index; Value : Integer_Type) is
      P : constant C.unsigned_long := Parameter (Stmt, Index);
   begin
      Check (Stmt, Native_Bind_Integer (Stmt.Handle, P, Interfaces.Integer_64 (Value)),
             "bind integer");
   end Set;

   overriding procedure Set
     (Stmt : in out Oracle_Statement; Index : Parameter_Index; Value : Float_Type) is
      P : constant C.unsigned_long := Parameter (Stmt, Index);
   begin
      Check (Stmt, Native_Bind_Real (Stmt.Handle, P, C.double (Value)), "bind real");
   exception
      when Constraint_Error =>
         raise Statement_Error with "Real outside native double range";
   end Set;

   overriding procedure Set
     (Stmt : in out Oracle_Statement; Index : Parameter_Index; Value : Text_Type) is
      P : constant C.unsigned_long := Parameter (Stmt, Index);
   begin
      Check (Stmt, Native_Bind_Text (Stmt.Handle, P, Value'Address,
             C.unsigned_long (Value'Length)), "bind text");
   end Set;

   overriding procedure Set
     (Stmt : in out Oracle_Statement; Index : Parameter_Index; Value : Decimal_Type) is
      P : constant C.unsigned_long := Parameter (Stmt, Index);
      S : constant String :=
        Ada.Strings.Fixed.Trim (Decimal_Type'Image (Value), Ada.Strings.Both);
   begin
      Check (Stmt, Native_Bind_Decimal (Stmt.Handle, P, S'Address,
             C.unsigned_long (S'Length)), "bind decimal");
   end Set;

   overriding procedure Set
     (Stmt : in out Oracle_Statement; Index : Parameter_Index; Value : Boolean_Type) is
   begin
      Stmt.Set (Index, Integer_Type'(Boolean_Type'Pos (Value)));
   end Set;

   overriding procedure Set
     (Stmt : in out Oracle_Statement; Index : Parameter_Index; Value : Time_Type) is
      P : constant C.unsigned_long := Parameter (Stmt, Index);
      Y : Ada.Calendar.Year_Number;
      M : Ada.Calendar.Month_Number;
      D : Ada.Calendar.Day_Number;
      H : F.Hour_Number;
      Min : F.Minute_Number;
      Sec : F.Second_Number;
      Fraction : F.Second_Duration;
      Nanoseconds : C.unsigned;
   begin
      F.Split (Value, Y, M, D, H, Min, Sec, Fraction, Time_Zone => 0);
      Nanoseconds := C.unsigned (Long_Long_Float (Fraction) * 1.0E9);
      if Nanoseconds > 999_999_999
        or else Duration (Long_Long_Float (Nanoseconds) / 1.0E9) /= Duration (Fraction)
      then
         raise Statement_Error with "Timestamp precision exceeds Oracle TIMESTAMP(9)";
      end if;
      Check (Stmt, Native_Bind_Timestamp
        (Stmt.Handle, P, C.int (Y), C.int (M), C.int (D),
         C.int (H), C.int (Min), C.int (Sec), Nanoseconds), "bind timestamp");
   end Set;

   overriding procedure Set
     (Stmt : in out Oracle_Statement; Index : Parameter_Index; Value : Binary_Type) is
      P : constant C.unsigned_long := Parameter (Stmt, Index);
   begin
      Check (Stmt, Native_Bind_Binary (Stmt.Handle, P, Value'Address,
             C.unsigned_long (Value'Length)), "bind binary");
   end Set;

   overriding procedure Set_Null
     (Stmt : in out Oracle_Statement; Index : Parameter_Index) is
      P : constant C.unsigned_long := Parameter (Stmt, Index);
   begin
      Check (Stmt, Native_Bind_Null (Stmt.Handle, P), "bind null");
   end Set_Null;

   overriding function Get
     (Stmt : Oracle_Statement; Column : Column_Index) return Integer_Type is
      Value : aliased Interfaces.Integer_64;
   begin
      Require_Kind (Stmt, Column, Integer_Code);
      if Native_Read_Integer (Stmt.Handle, Column_Number (Stmt, Column), Value'Access) /= 0 then
         raise Statement_Error with "Integer outside NATDB range";
      end if;
      return Integer_Type (Value);
   exception
      when Constraint_Error =>
         raise Statement_Error with "Integer outside NATDB range";
   end Get;

   overriding function Get
     (Stmt : Oracle_Statement; Column : Column_Index) return Float_Type is
      K : constant C.int := Kind (Stmt, Column);
      Value : aliased C.double;
   begin
      if K /= Integer_Code and then K /= Real_Code then
         raise Statement_Error with "NULL or incompatible real";
      end if;
      if Native_Read_Real (Stmt.Handle, Column_Number (Stmt, Column), Value'Access) /= 0 then
         raise Statement_Error with "Real outside NATDB range";
      end if;
      return Float_Type (Value);
   exception
      when Constraint_Error =>
         raise Statement_Error with "Real outside NATDB range";
   end Get;

   overriding function Get
     (Stmt : Oracle_Statement; Column : Column_Index) return Text_Type is
   begin
      Require_Kind (Stmt, Column, Text_Code);
      return Raw_Text (Stmt, Column);
   end Get;

   overriding function Get
     (Stmt : Oracle_Statement; Column : Column_Index) return Decimal_Type is
      K : constant C.int := Kind (Stmt, Column);
   begin
      if K = Integer_Code then
         return Decimal_Type (Integer_Type'(Stmt.Get (Column)));
      elsif K = Decimal_Code or else K = Text_Code then
         declare
            S : constant String := Raw_Text (Stmt, Column);
            Point : Boolean := False;
            Digits_After : Natural := 0;
            Digits_Seen : Natural := 0;
         begin
            for I in S'Range loop
               if S (I) in '0' .. '9' then
                  Digits_Seen := Digits_Seen + 1;
                  if Point then
                     Digits_After := Digits_After + 1;
                     if Digits_After > Decimal_Type'Scale and then S (I) /= '0' then
                        raise Statement_Error with "Decimal precision exceeds NATDB scale";
                     end if;
                  end if;
               elsif S (I) = '.' and then not Point then
                  Point := True;
               elsif I = S'First and then S (I) in '+' | '-' then
                  null;
               else
                  raise Statement_Error with "Invalid decimal text";
               end if;
            end loop;
            if Digits_Seen = 0 then
               raise Statement_Error with "Invalid decimal text";
            end if;
            return Decimal_Type'Value (S);
         end;
      else
         raise Statement_Error with "Exact decimal requires DECIMAL, integer or text";
      end if;
   exception
      when Constraint_Error =>
         raise Statement_Error with "Decimal outside NATDB range";
   end Get;

   overriding function Get
     (Stmt : Oracle_Statement; Column : Column_Index) return Boolean_Type is
      V : constant Integer_Type := Stmt.Get (Column);
   begin
      case V is
         when 0 => return False;
         when 1 => return True;
         when others => raise Statement_Error with "Invalid Boolean value";
      end case;
   end Get;

   overriding function Get
     (Stmt : Oracle_Statement; Column : Column_Index) return Time_Type is
      K : constant C.int := Kind (Stmt, Column);
   begin
      if K /= Timestamp_Code and then K /= Text_Code then
         raise Statement_Error with "NULL or incompatible timestamp";
      end if;
      declare
         S : constant String := Raw_Text (Stmt, Column);
      begin
         if S'Length = 19 then
            return F.Value (S, Time_Zone => 0);
         elsif S'Length > 20 and then S (S'First + 19) = '.' then
            for Ch of S (S'First + 20 .. S'Last) loop
               if Ch not in '0' .. '9' then
                  raise Statement_Error with "Invalid timestamp fraction";
               end if;
            end loop;
            return F.Value (S (S'First .. S'First + 18), Time_Zone => 0)
              + Duration'Value ("0" & S (S'First + 19 .. S'Last));
         else
            raise Statement_Error with "Invalid timestamp text";
         end if;
      end;
   exception
      when Constraint_Error | Ada.Calendar.Time_Error =>
         raise Statement_Error with "Invalid timestamp text";
   end Get;

   overriding function Get
     (Stmt : Oracle_Statement; Column : Column_Index) return Binary_Type is
   begin
      Require_Kind (Stmt, Column, Binary_Code);
      declare
         Index : constant C.unsigned := Column_Number (Stmt, Column);
         N : constant Ada.Streams.Stream_Element_Offset :=
           Ada.Streams.Stream_Element_Offset (Length (Stmt, Index));
         Buffer : aliased Binary_Type (1 .. N + 1) := (others => 0);
      begin
         if N > 0 then
            Check (Stmt, Native_Read (Stmt.Handle, Index, Buffer'Address,
                   C.unsigned_long (Buffer'Length)), "read binary");
         end if;
         return Buffer (1 .. N);
      end;
   end Get;

   overriding function Is_Null
     (Stmt : Oracle_Statement; Column : Column_Index) return Boolean is
     (Kind (Stmt, Column) = Null_Code);

   overriding function Column_Count (Stmt : Oracle_Statement) return Natural is
   begin
      Require_Statement (Stmt);
      return Natural (Native_Column_Count (Stmt.Handle));
   end Column_Count;

   overriding function Column_Name
     (Stmt : Oracle_Statement; Column : Column_Index) return String is
      Name : constant CS.chars_ptr :=
        Native_Column_Name (Stmt.Handle, Column_Number (Stmt, Column));
   begin
      if Name = CS.Null_Ptr then
         raise Statement_Error with "Column name unavailable";
      end if;
      return CS.Value (Name);
   end Column_Name;

   overriding function Affected_Rows (Stmt : Oracle_Statement) return Natural is
   begin
      Require_Statement (Stmt);
      if Stmt.State /= Exhausted then
         raise Statement_Error with "Statement has not completed";
      end if;
      return Stmt.Count;
   end Affected_Rows;
end NATDB.Backend.Oracle;
