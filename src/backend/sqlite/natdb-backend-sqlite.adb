with Ada.Calendar;
with Ada.Calendar.Formatting;
with Ada.Strings;
with Ada.Strings.Fixed;
with Ada.Streams;
with Interfaces;
with Interfaces.C;
with Interfaces.C.Strings;
with NATDB.Backend.SQLite.Native;

package body NATDB.Backend.SQLite is

   package C renames Interfaces.C;
   package CS renames Interfaces.C.Strings;
   package F renames Ada.Calendar.Formatting;

   use type C.int;
   use type CS.chars_ptr;
   use type System.Address;
   use type Interfaces.Integer_64;
   use type Ada.Calendar.Time;

   Null_Address : constant System.Address := System.Null_Address;

   function Message (DB : System.Address; Code : C.int; Operation : String)
      return String is
   begin
      if DB /= Null_Address then
         declare
            Msg : constant CS.chars_ptr := Native.Error (DB);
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
      if Code /= Native.OK then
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
      if Index > Natural (Native.Parameter_Count (Stmt.Handle)) then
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
      return Native.Column_Type (Stmt.Handle, Index);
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
      Code := Native.Open (Buffer'Address, Handle'Access, 6, Null_Address);
      DB.Handle := Handle;
      if Code /= Native.OK then
         raise Connection_Error with Message (Handle, Code, "open");
      end if;
      Check (DB.Handle, Native.Timeout (DB.Handle, 5000), "busy timeout");
      DB.Execute ("PRAGMA foreign_keys = ON");
   exception
      when others =>
         -- Only dispose of a handle obtained by this invocation.
         if Handle /= Null_Address then
            declare
               Ignored : constant C.int := Native.Close_V2 (Handle);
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
         Code := Native.Close (DB.Handle);
         if Code /= Native.OK then
            raise Connection_Error with Message (DB.Handle, Code, "close");
         end if;
         DB.Handle := Null_Address;
      end if;
   end Close;

   overriding procedure Finalize (DB : in out SQLite_Type) is
   begin
      if DB.Is_Open then
         declare
            Ignored : constant C.int := Native.Close_V2 (DB.Handle);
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
         Code := Native.Prepare (DB.Handle, Buffer'Address, -1,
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
      if Native.Autocommit (DB.Handle) = 0 then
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
      if Native.Autocommit (DB.Handle) = 0 then
         DB.Execute ("ROLLBACK");
      end if;
   end Rollback;

   procedure Advance (Stmt : in out SQLite_Statement) is
      Before : constant Interfaces.Integer_64 :=
        Native.Total_Changes (Stmt.DB_Handle);
      Code : constant C.int := Native.Step (Stmt.Handle);
   begin
      Stmt.Changed := Stmt.Changed or else
        Native.Total_Changes (Stmt.DB_Handle) /= Before;
      case Code is
         when Native.Row_Code =>
            Stmt.State := Pending_Row;
         when Native.Done_Code =>
            Stmt.State := Exhausted;
            if Stmt.Changed and then Native.Readonly (Stmt.Handle) = 0 then
               Stmt.Count := Natural (Native.Changes (Stmt.DB_Handle));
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
      Ignored := Native.Reset (Stmt.Handle);
      Stmt.State := Ready;
      Stmt.Count := 0;
      Stmt.Changed := False;
      Check (Stmt.DB_Handle, Native.Clear (Stmt.Handle), "clear bindings");
   end Reset;

   overriding procedure Close (Stmt : in out SQLite_Statement) is
   begin
      if Stmt.Handle /= Null_Address then
         declare
            Ignored : constant C.int := Native.Finalize (Stmt.Handle);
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
      Check (Stmt.DB_Handle, Native.Bind_Int (Stmt.Handle, Parameter (Stmt, Index),
             Interfaces.Integer_64 (Value)), "bind integer");
   end Set;

   overriding procedure Set
     (Stmt : in out SQLite_Statement; Index : Parameter_Index; Value : Float_Type) is
   begin
      Check (Stmt.DB_Handle, Native.Bind_Real (Stmt.Handle, Parameter (Stmt, Index),
             C.double (Value)), "bind real");
   end Set;

   overriding procedure Set
     (Stmt : in out SQLite_Statement; Index : Parameter_Index; Value : Text_Type) is
      Buffer : aliased constant C.char_array := C.To_C (Value);
   begin
      Check (Stmt.DB_Handle, Native.Bind_Text (Stmt.Handle, Parameter (Stmt, Index),
             Buffer'Address, C.int (Value'Length), Native.Transient), "bind text");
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
         Check (Stmt.DB_Handle, Native.Bind_Zero_Blob (Stmt.Handle, P, 0), "bind empty blob");
      else
         Check (Stmt.DB_Handle, Native.Bind_Blob (Stmt.Handle, P, Value'Address,
                C.int (Value'Length), Native.Transient), "bind blob");
      end if;
   end Set;

   overriding procedure Set_Null
     (Stmt : in out SQLite_Statement; Index : Parameter_Index) is
   begin
      Check (Stmt.DB_Handle, Native.Bind_Null (Stmt.Handle, Parameter (Stmt, Index)),
             "bind null");
   end Set_Null;

   overriding function Get
     (Stmt : SQLite_Statement; Column : Column_Index) return Integer_Type is
   begin
      Require_Kind (Stmt, Column, Native.Int_Code);
      return Integer_Type (Native.Column_Int (Stmt.Handle, Column_Number (Stmt, Column)));
   end Get;

   overriding function Get
     (Stmt : SQLite_Statement; Column : Column_Index) return Float_Type is
      K : constant C.int := Kind (Stmt, Column);
   begin
      if K /= Native.Float_Code and then K /= Native.Int_Code then
         raise Statement_Error with "NULL or incompatible real";
      end if;
      return Float_Type (Native.Column_Real (Stmt.Handle, Column_Number (Stmt, Column)));
   end Get;

   overriding function Get
     (Stmt : SQLite_Statement; Column : Column_Index) return Text_Type is
      Index : constant C.int := Column_Number (Stmt, Column);
      Source : System.Address;
      Bytes : C.int;
   begin
      Require_Kind (Stmt, Column, Native.Text_Code);
      Source := Native.Column_Text (Stmt.Handle, Index);
      Bytes := Native.Column_Bytes (Stmt.Handle, Index);
      if Source = Null_Address then
         raise Statement_Error with "SQLite text unavailable";
      end if;
      if Bytes = 0 then
         return "";
      end if;
      declare
         Value : aliased String (1 .. Natural (Bytes)) := (others => ASCII.NUL);
         Ignored : constant System.Address :=
           Native.Copy_Bytes (Value'Address, Source, C.size_t (Bytes));
         pragma Unreferenced (Ignored);
      begin
         return Value;
      end;
   end Get;

   overriding function Get
     (Stmt : SQLite_Statement; Column : Column_Index) return Decimal_Type is
      K : constant C.int := Kind (Stmt, Column);
   begin
      if K = Native.Int_Code then
         return Decimal_Type (Integer_Type'(Stmt.Get (Column)));
      elsif K = Native.Text_Code then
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
      Require_Kind (Stmt, Column, Native.Blob_Code);
      Source := Native.Column_Blob (Stmt.Handle, Index);
      Bytes := Native.Column_Bytes (Stmt.Handle, Index);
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
                 Native.Copy_Bytes (Value'Address, Source, C.size_t (Bytes));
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
     (Kind (Stmt, Column) = Native.Null_Code);

   overriding function Column_Count (Stmt : SQLite_Statement) return Natural is
   begin
      Require_Statement (Stmt);
      return Natural (Native.Column_Count (Stmt.Handle));
   end Column_Count;

   overriding function Column_Name
     (Stmt : SQLite_Statement; Column : Column_Index) return String is
      Name : constant CS.chars_ptr :=
        Native.Column_Name (Stmt.Handle, Column_Number (Stmt, Column));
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
