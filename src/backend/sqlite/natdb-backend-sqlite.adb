with Ada.Calendar;
with Ada.Calendar.Formatting;
with Ada.Strings;
with Ada.Strings.Fixed;
with Ada.Streams;
with Interfaces;
with Interfaces.C;
with Interfaces.C.Strings;
with System.Storage_Elements;

package body NATDB.Backend.SQLite is

   package C renames Interfaces.C;
   package CS renames Interfaces.C.Strings;
   package SSE renames System.Storage_Elements;
   package F renames Ada.Calendar.Formatting;

   use type C.int;
   use type CS.chars_ptr;
   use type System.Address;
   use type Interfaces.Integer_64;
   use type Ada.Calendar.Time;

   OK : constant C.int := 0;
   Row_Code : constant C.int := 100;
   Done_Code : constant C.int := 101;
   Int_Code : constant C.int := 1;
   Float_Code : constant C.int := 2;
   Text_Code : constant C.int := 3;
   Blob_Code : constant C.int := 4;
   Null_Code : constant C.int := 5;
   Null_Address : constant System.Address := System.Null_Address;
   Transient : constant System.Address :=
     SSE.To_Address (SSE.Integer_Address'Last);

   function Native_Open
     (Filename : System.Address; DB : access System.Address;
      Flags : C.int; VFS : System.Address) return C.int
     with Import, Convention => C, External_Name => "sqlite3_open_v2";
   function Native_Close (DB : System.Address) return C.int
     with Import, Convention => C, External_Name => "sqlite3_close";
   function Native_Close_V2 (DB : System.Address) return C.int
     with Import, Convention => C, External_Name => "sqlite3_close_v2";
   function Native_Error (DB : System.Address) return CS.chars_ptr
     with Import, Convention => C, External_Name => "sqlite3_errmsg";
   function Native_Timeout (DB : System.Address; MS : C.int) return C.int
     with Import, Convention => C, External_Name => "sqlite3_busy_timeout";
   function Native_Prepare
     (DB, SQL : System.Address; Length : C.int;
      Stmt : access System.Address; Tail : access CS.chars_ptr) return C.int
     with Import, Convention => C, External_Name => "sqlite3_prepare_v2";
   function Native_Finalize (Stmt : System.Address) return C.int
     with Import, Convention => C, External_Name => "sqlite3_finalize";
   function Native_Reset (Stmt : System.Address) return C.int
     with Import, Convention => C, External_Name => "sqlite3_reset";
   function Native_Clear (Stmt : System.Address) return C.int
     with Import, Convention => C, External_Name => "sqlite3_clear_bindings";
   function Native_Parameter_Count (Stmt : System.Address) return C.int
     with Import, Convention => C, External_Name => "sqlite3_bind_parameter_count";
   function Native_Bind_Int
     (Stmt : System.Address; Index : C.int; Value : Interfaces.Integer_64)
      return C.int
     with Import, Convention => C, External_Name => "sqlite3_bind_int64";
   function Native_Bind_Real
     (Stmt : System.Address; Index : C.int; Value : C.double) return C.int
     with Import, Convention => C, External_Name => "sqlite3_bind_double";
   function Native_Bind_Text
     (Stmt : System.Address; Index : C.int; Value : System.Address;
      Length : C.int; Destructor : System.Address) return C.int
     with Import, Convention => C, External_Name => "sqlite3_bind_text";
   function Native_Bind_Blob
     (Stmt : System.Address; Index : C.int; Value : System.Address;
      Length : C.int; Destructor : System.Address) return C.int
     with Import, Convention => C, External_Name => "sqlite3_bind_blob";
   function Native_Bind_Zero_Blob
     (Stmt : System.Address; Index, Length : C.int) return C.int
     with Import, Convention => C, External_Name => "sqlite3_bind_zeroblob";
   function Native_Bind_Null (Stmt : System.Address; Index : C.int) return C.int
     with Import, Convention => C, External_Name => "sqlite3_bind_null";
   function Native_Step (Stmt : System.Address) return C.int
     with Import, Convention => C, External_Name => "sqlite3_step";
   function Native_Column_Count (Stmt : System.Address) return C.int
     with Import, Convention => C, External_Name => "sqlite3_column_count";
   function Native_Column_Name (Stmt : System.Address; Column : C.int)
      return CS.chars_ptr
     with Import, Convention => C, External_Name => "sqlite3_column_name";
   function Native_Column_Type (Stmt : System.Address; Column : C.int) return C.int
     with Import, Convention => C, External_Name => "sqlite3_column_type";
   function Native_Column_Int (Stmt : System.Address; Column : C.int)
      return Interfaces.Integer_64
     with Import, Convention => C, External_Name => "sqlite3_column_int64";
   function Native_Column_Real (Stmt : System.Address; Column : C.int)
      return C.double
     with Import, Convention => C, External_Name => "sqlite3_column_double";
   function Native_Column_Text (Stmt : System.Address; Column : C.int)
      return System.Address
     with Import, Convention => C, External_Name => "sqlite3_column_text";
   function Native_Column_Blob (Stmt : System.Address; Column : C.int)
      return System.Address
     with Import, Convention => C, External_Name => "sqlite3_column_blob";
   function Native_Column_Bytes (Stmt : System.Address; Column : C.int)
      return C.int
     with Import, Convention => C, External_Name => "sqlite3_column_bytes";
   function Native_Changes (DB : System.Address) return Interfaces.Integer_64
     with Import, Convention => C, External_Name => "sqlite3_changes64";
   function Native_Total_Changes (DB : System.Address) return Interfaces.Integer_64
     with Import, Convention => C, External_Name => "sqlite3_total_changes64";
   function Native_Readonly (Stmt : System.Address) return C.int
     with Import, Convention => C, External_Name => "sqlite3_stmt_readonly";
   function Native_Autocommit (DB : System.Address) return C.int
     with Import, Convention => C, External_Name => "sqlite3_get_autocommit";
   function Copy_Bytes (Destination, Source : System.Address; Length : C.size_t)
      return System.Address
     with Import, Convention => C, External_Name => "memcpy";

   function Message (DB : System.Address; Code : C.int; Operation : String)
      return String is
   begin
      if DB /= Null_Address then
         declare
            Msg : constant CS.chars_ptr := Native_Error (DB);
         begin
            if Msg /= CS.Null_Ptr then
               return "SQLite " & Operation & ": " & CS.Value (Msg);
            end if;
         end;
      end if;
      return "SQLite " & Operation & ":" & C.int'Image (Code);
   end Message;

   procedure Check (DB : System.Address; Code : C.int; Operation : String) is
   begin
      if Code /= OK then
         raise Database_Error with Message (DB, Code, Operation);
      end if;
   end Check;

   procedure Require_Open (DB : SQLite_Type) is
   begin
      if not DB.Is_Open then
         raise Connection_Error with "Connection is closed";
      end if;
   end Require_Open;

   procedure Require_Statement (Stmt : SQLite_Statement) is
   begin
      if Stmt.Handle = Null_Address then
         raise Statement_Error with "Statement is closed";
      end if;
   end Require_Statement;

   function Parameter
     (Stmt : SQLite_Statement; Index : Parameter_Index) return C.int is
   begin
      Require_Statement (Stmt);
      if Stmt.State /= Ready then
         raise Statement_Error with "Reset the statement before binding";
      end if;
      if Index > Natural (Native_Parameter_Count (Stmt.Handle)) then
         raise Statement_Error with "Parameter index out of range";
      end if;
      return C.int (Index);
   end Parameter;

   function Column_Number
     (Stmt : SQLite_Statement; Column : Column_Index) return C.int is
   begin
      Require_Statement (Stmt);
      if Column > Stmt.Column_Count then
         raise Statement_Error with "Column index out of range";
      end if;
      return C.int (Column - 1);
   end Column_Number;

   function Kind (Stmt : SQLite_Statement; Column : Column_Index) return C.int is
      Index : constant C.int := Column_Number (Stmt, Column);
   begin
      if Stmt.State /= At_Row then
         raise Statement_Error with "No current result row";
      end if;
      return Native_Column_Type (Stmt.Handle, Index);
   end Kind;

   procedure Require_Kind
     (Stmt : SQLite_Statement; Column : Column_Index; Expected : C.int) is
   begin
      if Kind (Stmt, Column) /= Expected then
         raise Statement_Error with "NULL or incompatible result type";
      end if;
   end Require_Kind;

   overriding function Is_Open (DB : SQLite_Type) return Boolean is
     (DB.Handle /= Null_Address);

   overriding procedure Open (DB : in out SQLite_Type) is
   begin
      DB.Open (Filename => ":memory:");
   end Open;

   procedure Open (DB : in out SQLite_Type; Filename : String) is
      Buffer : aliased constant C.char_array := C.To_C (Filename);
      Handle : aliased System.Address := Null_Address;
      Code : C.int;
   begin
      if DB.Is_Open or else Filename = "" then
         raise Connection_Error with "Connection already open or empty filename";
      end if;
      for Ch of Filename loop
         if Ch = Character'Val (0) then
            raise Connection_Error with "NUL in filename";
         end if;
      end loop;
      Code := Native_Open (Buffer'Address, Handle'Access, 6, Null_Address);
      DB.Handle := Handle;
      if Code /= OK then
         raise Connection_Error with Message (Handle, Code, "open");
      end if;
      Check (DB.Handle, Native_Timeout (DB.Handle, 5000), "busy timeout");
      DB.Execute ("PRAGMA foreign_keys = ON");
   exception
      when others =>
         -- Only dispose of a handle obtained by this invocation.
         if Handle /= Null_Address then
            declare
               Ignored : constant C.int := Native_Close_V2 (Handle);
               pragma Unreferenced (Ignored);
            begin
               DB.Handle := Null_Address;
            end;
         end if;
         raise;
   end Open;

   overriding procedure Close (DB : in out SQLite_Type) is
      Code : C.int;
   begin
      if DB.Is_Open then
         Code := Native_Close (DB.Handle);
         if Code /= OK then
            raise Connection_Error with Message (DB.Handle, Code, "close");
         end if;
         DB.Handle := Null_Address;
      end if;
   end Close;

   overriding procedure Finalize (DB : in out SQLite_Type) is
   begin
      if DB.Is_Open then
         declare
            Ignored : constant C.int := Native_Close_V2 (DB.Handle);
            pragma Unreferenced (Ignored);
         begin
            DB.Handle := Null_Address;
         end;
      end if;
   end Finalize;

   overriding function Prepare (DB : in out SQLite_Type; SQL : String)
      return Statement_Type'Class is
      Buffer : aliased constant C.char_array := C.To_C (SQL);
      Handle : aliased System.Address := Null_Address;
      Tail : aliased CS.chars_ptr := CS.Null_Ptr;
      Code : C.int;
   begin
      Require_Open (DB);
      if SQL'Length = 0 then
         raise Statement_Error with "Empty SQL statement";
      end if;
      for Ch of SQL loop
         if Ch = Character'Val (0) then
            raise Statement_Error with "NUL in SQL statement";
         end if;
      end loop;

      -- The actual statement is built in the caller's result object.
      -- Finalize also runs if initialization of that object fails.
      return S : SQLite_Statement do
         Code := Native_Prepare (DB.Handle, Buffer'Address, -1,
                                 Handle'Access, Tail'Access);
         S.Handle := Handle;
         S.DB_Handle := DB.Handle;
         Check (DB.Handle, Code, "prepare");
         if Handle = Null_Address then
            raise Statement_Error with "Empty prepared statement";
         end if;
         if Tail /= CS.Null_Ptr then
            for Ch of String'(CS.Value (Tail)) loop
               if Ch not in ' ' | ASCII.HT | ASCII.LF | ASCII.CR | ASCII.FF then
                  raise Statement_Error with "Prepare accepts one SQL statement";
               end if;
            end loop;
         end if;
         S.State := Ready;
      end return;
   end Prepare;

   overriding procedure Execute (DB : in out SQLite_Type; SQL : String) is
      Stmt : Statement_Type'Class := DB.Prepare (SQL);
   begin
      Stmt.Execute;
      while Stmt.Next loop
         null;
      end loop;
   end Execute;

   overriding procedure Begin_Transaction (DB : in out SQLite_Type) is
   begin
      Require_Open (DB);
      if Native_Autocommit (DB.Handle) = 0 then
         raise Connection_Error with "Nested transactions are not supported";
      end if;
      DB.Execute ("BEGIN");
   end Begin_Transaction;

   overriding procedure Commit (DB : in out SQLite_Type) is
   begin
      DB.Execute ("COMMIT");
   end Commit;

   overriding procedure Rollback (DB : in out SQLite_Type) is
   begin
      Require_Open (DB);
      if Native_Autocommit (DB.Handle) = 0 then
         DB.Execute ("ROLLBACK");
      end if;
   end Rollback;

   procedure Advance (Stmt : in out SQLite_Statement) is
      Before : constant Interfaces.Integer_64 :=
        Native_Total_Changes (Stmt.DB_Handle);
      Code : constant C.int := Native_Step (Stmt.Handle);
   begin
      Stmt.Changed := Stmt.Changed or else
        Native_Total_Changes (Stmt.DB_Handle) /= Before;
      case Code is
         when Row_Code =>
            Stmt.State := Pending_Row;
         when Done_Code =>
            Stmt.State := Exhausted;
            if Stmt.Changed and then Native_Readonly (Stmt.Handle) = 0 then
               Stmt.Count := Natural (Native_Changes (Stmt.DB_Handle));
            end if;
         when others =>
            Stmt.State := Failed;
            Check (Stmt.DB_Handle, Code, "step");
      end case;
   end Advance;

   overriding procedure Execute (Stmt : in out SQLite_Statement) is
   begin
      Require_Statement (Stmt);
      if Stmt.State /= Ready then
         raise Statement_Error with "Reset the statement before executing";
      end if;
      Advance (Stmt);
   end Execute;

   overriding function Next (Stmt : in out SQLite_Statement) return Boolean is
   begin
      Require_Statement (Stmt);
      case Stmt.State is
         when At_Row => Advance (Stmt);
         when Pending_Row | Exhausted => null;
         when others =>
            raise Statement_Error with "Execute the statement before fetching";
      end case;
      if Stmt.State = Pending_Row then
         Stmt.State := At_Row;
         return True;
      end if;
      return False;
   end Next;

   overriding procedure Reset (Stmt : in out SQLite_Statement) is
      Ignored : C.int;
      pragma Unreferenced (Ignored);
   begin
      Require_Statement (Stmt);
      -- sqlite3_reset reports a previous step failure, which was already raised.
      Ignored := Native_Reset (Stmt.Handle);
      Stmt.State := Ready;
      Stmt.Count := 0;
      Stmt.Changed := False;
      Check (Stmt.DB_Handle, Native_Clear (Stmt.Handle), "clear bindings");
   end Reset;

   overriding procedure Close (Stmt : in out SQLite_Statement) is
   begin
      if Stmt.Handle /= Null_Address then
         declare
            Ignored : constant C.int := Native_Finalize (Stmt.Handle);
            pragma Unreferenced (Ignored);
         begin
            Stmt.Handle := Null_Address;
         end;
      end if;
      Stmt.DB_Handle := Null_Address;
      Stmt.State := Closed;
   end Close;

   overriding procedure Finalize (Stmt : in out SQLite_Statement) is
   begin
      Stmt.Close;
   end Finalize;

   overriding procedure Set
     (Stmt : in out SQLite_Statement; Index : Parameter_Index; Value : Integer_Type) is
   begin
      Check (Stmt.DB_Handle, Native_Bind_Int (Stmt.Handle, Parameter (Stmt, Index),
             Interfaces.Integer_64 (Value)), "bind integer");
   end Set;

   overriding procedure Set
     (Stmt : in out SQLite_Statement; Index : Parameter_Index; Value : Float_Type) is
   begin
      Check (Stmt.DB_Handle, Native_Bind_Real (Stmt.Handle, Parameter (Stmt, Index),
             C.double (Value)), "bind real");
   end Set;

   overriding procedure Set
     (Stmt : in out SQLite_Statement; Index : Parameter_Index; Value : Text_Type) is
      Buffer : aliased constant C.char_array := C.To_C (Value);
   begin
      Check (Stmt.DB_Handle, Native_Bind_Text (Stmt.Handle, Parameter (Stmt, Index),
             Buffer'Address, C.int (Value'Length), Transient), "bind text");
   end Set;

   overriding procedure Set
     (Stmt : in out SQLite_Statement; Index : Parameter_Index; Value : Decimal_Type) is
   begin
      -- Use TEXT affinity for exact decimals. NUMERIC/REAL can coerce to binary float.
      Stmt.Set (Index, Ada.Strings.Fixed.Trim (Decimal_Type'Image (Value), Ada.Strings.Both));
   end Set;

   overriding procedure Set
     (Stmt : in out SQLite_Statement; Index : Parameter_Index; Value : Boolean_Type) is
   begin
      Stmt.Set (Index, Integer_Type'(Boolean_Type'Pos (Value)));
   end Set;

   overriding procedure Set
     (Stmt : in out SQLite_Statement; Index : Parameter_Index; Value : Time_Type) is
      Y : Ada.Calendar.Year_Number;
      M : Ada.Calendar.Month_Number;
      D : Ada.Calendar.Day_Number;
      H : F.Hour_Number;
      Min : F.Minute_Number;
      Sec : F.Second_Number;
      Fraction : F.Second_Duration;
   begin
      F.Split (Value, Y, M, D, H, Min, Sec, Fraction, Time_Zone => 0);
      declare
         S : constant String :=
           Ada.Strings.Fixed.Trim (Duration'Image (Duration (Fraction)), Ada.Strings.Both);
      begin
         Stmt.Set (Index, F.Image (Value, Include_Time_Fraction => False, Time_Zone => 0)
                   & S (S'First + 1 .. S'Last));
      end;
   end Set;

   overriding procedure Set
     (Stmt : in out SQLite_Statement; Index : Parameter_Index; Value : Binary_Type) is
      P : constant C.int := Parameter (Stmt, Index);
   begin
      if Value'Length = 0 then
         Check (Stmt.DB_Handle, Native_Bind_Zero_Blob (Stmt.Handle, P, 0), "bind empty blob");
      else
         Check (Stmt.DB_Handle, Native_Bind_Blob (Stmt.Handle, P, Value'Address,
                C.int (Value'Length), Transient), "bind blob");
      end if;
   end Set;

   overriding procedure Set_Null
     (Stmt : in out SQLite_Statement; Index : Parameter_Index) is
   begin
      Check (Stmt.DB_Handle, Native_Bind_Null (Stmt.Handle, Parameter (Stmt, Index)),
             "bind null");
   end Set_Null;

   overriding function Get
     (Stmt : SQLite_Statement; Column : Column_Index) return Integer_Type is
   begin
      Require_Kind (Stmt, Column, Int_Code);
      return Integer_Type (Native_Column_Int (Stmt.Handle, Column_Number (Stmt, Column)));
   end Get;

   overriding function Get
     (Stmt : SQLite_Statement; Column : Column_Index) return Float_Type is
      K : constant C.int := Kind (Stmt, Column);
   begin
      if K /= Float_Code and then K /= Int_Code then
         raise Statement_Error with "NULL or incompatible real";
      end if;
      return Float_Type (Native_Column_Real (Stmt.Handle, Column_Number (Stmt, Column)));
   end Get;

   overriding function Get
     (Stmt : SQLite_Statement; Column : Column_Index) return Text_Type is
      Index : constant C.int := Column_Number (Stmt, Column);
      Source : System.Address;
      Bytes : C.int;
   begin
      Require_Kind (Stmt, Column, Text_Code);
      Source := Native_Column_Text (Stmt.Handle, Index);
      Bytes := Native_Column_Bytes (Stmt.Handle, Index);
      if Source = Null_Address then
         raise Statement_Error with "SQLite text unavailable";
      end if;
      if Bytes = 0 then
         return "";
      end if;
      declare
         Value : aliased String (1 .. Natural (Bytes)) := (others => ASCII.NUL);
         Ignored : constant System.Address :=
           Copy_Bytes (Value'Address, Source, C.size_t (Bytes));
         pragma Unreferenced (Ignored);
      begin
         return Value;
      end;
   end Get;

   overriding function Get
     (Stmt : SQLite_Statement; Column : Column_Index) return Decimal_Type is
      K : constant C.int := Kind (Stmt, Column);
   begin
      if K = Int_Code then
         return Decimal_Type (Integer_Type'(Stmt.Get (Column)));
      elsif K = Text_Code then
         declare
            S : constant String := Text_Type'(Stmt.Get (Column));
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
         raise Statement_Error with "Exact decimal requires TEXT or INTEGER storage";
      end if;
   exception
      when Constraint_Error =>
         raise Statement_Error with "Decimal outside NATDB range";
   end Get;

   overriding function Get
     (Stmt : SQLite_Statement; Column : Column_Index) return Boolean_Type is
      V : constant Integer_Type := Stmt.Get (Column);
   begin
      case V is
         when 0 => return False;
         when 1 => return True;
         when others => raise Statement_Error with "Invalid Boolean value";
      end case;
   end Get;

   overriding function Get
     (Stmt : SQLite_Statement; Column : Column_Index) return Time_Type is
      S : constant String := Text_Type'(Stmt.Get (Column));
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
   exception
      when Constraint_Error | Ada.Calendar.Time_Error =>
         raise Statement_Error with "Invalid timestamp text";
   end Get;

   overriding function Get
     (Stmt : SQLite_Statement; Column : Column_Index) return Binary_Type is
      Index : constant C.int := Column_Number (Stmt, Column);
      Source : System.Address;
      Bytes : C.int;
   begin
      Require_Kind (Stmt, Column, Blob_Code);
      Source := Native_Column_Blob (Stmt.Handle, Index);
      Bytes := Native_Column_Bytes (Stmt.Handle, Index);
      if Bytes > 0 and then Source = Null_Address then
         raise Statement_Error with "SQLite blob unavailable";
      end if;
      declare
         Value : aliased Binary_Type (1 .. Ada.Streams.Stream_Element_Offset (Bytes)) :=
           (others => 0);
      begin
         if Bytes > 0 then
            declare
               Ignored : constant System.Address :=
                 Copy_Bytes (Value'Address, Source, C.size_t (Bytes));
               pragma Unreferenced (Ignored);
            begin
               null;
            end;
         end if;
         return Value;
      end;
   end Get;

   overriding function Is_Null
     (Stmt : SQLite_Statement; Column : Column_Index) return Boolean is
     (Kind (Stmt, Column) = Null_Code);

   overriding function Column_Count (Stmt : SQLite_Statement) return Natural is
   begin
      Require_Statement (Stmt);
      return Natural (Native_Column_Count (Stmt.Handle));
   end Column_Count;

   overriding function Column_Name
     (Stmt : SQLite_Statement; Column : Column_Index) return String is
      Name : constant CS.chars_ptr :=
        Native_Column_Name (Stmt.Handle, Column_Number (Stmt, Column));
   begin
      if Name = CS.Null_Ptr then
         raise Statement_Error with "Column name unavailable";
      end if;
      return CS.Value (Name);
   end Column_Name;

   overriding function Affected_Rows (Stmt : SQLite_Statement) return Natural is
   begin
      Require_Statement (Stmt);
      if Stmt.State /= Exhausted then
         raise Statement_Error with "Statement has not completed";
      end if;
      return Stmt.Count;
   end Affected_Rows;

end NATDB.Backend.SQLite;
