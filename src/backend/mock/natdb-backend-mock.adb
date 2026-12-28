with Ada.Containers.Ordered_Maps;
with Ada.Streams;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;

package body NATDB.Backend.Mock is
   use type Ada.Calendar.Time;

   -- Only lifecycle counters and fault flags are shared between a mock
   -- connection and its statements. Stable tokens avoid unchecked access
   -- to a connection object that has already been finalized.
   type Fault_Flags is array (Fault_Point) of Boolean;
   type Shared_State is record
      Owner          : Boolean := True;
      Opened         : Boolean := False;
      In_Transaction : Boolean := False;
      Active         : Natural := 0;
      Pending        : Natural := 0;
      Faults         : Fault_Flags := (others => False);
   end record;

   package State_Maps is new Ada.Containers.Ordered_Maps
     (Key_Type => Natural, Element_Type => Shared_State);

   protected Lifetimes is
      procedure Create (Handle : out Natural);
      function Read (Handle : Natural) return Shared_State;
      procedure Write (Handle : Natural; State : Shared_State);
      procedure Release_Owner (Handle : Natural);
      procedure Release_Statement (Handle : Natural);
   private
      States : State_Maps.Map;
      Last_Id : Natural := 0;
   end Lifetimes;

   protected body Lifetimes is
      procedure Create (Handle : out Natural) is
      begin
         if Last_Id = Natural'Last then
            raise Storage_Error with "Mock connection identifiers exhausted";
         end if;
         Last_Id := Last_Id + 1;
         States.Insert (Last_Id, Shared_State'(others => <>));
         Handle := Last_Id;
      end Create;

      function Read (Handle : Natural) return Shared_State is
      begin
         return States.Element (Handle);
      end Read;

      procedure Write (Handle : Natural; State : Shared_State) is
      begin
         States.Replace (Handle, State);
      end Write;

      procedure Release_Owner (Handle : Natural) is
         State : Shared_State := States.Element (Handle);
      begin
         if State.Active = 0 then
            States.Delete (Handle);
         else
            State.Owner := False;
            State.Opened := False;
            State.In_Transaction := False;
            States.Replace (Handle, State);
         end if;
      end Release_Owner;

      procedure Release_Statement (Handle : Natural) is
         State : Shared_State := States.Element (Handle);
      begin
         State.Active := State.Active - 1;
         if not State.Owner and then State.Active = 0 then
            States.Delete (Handle);
         else
            States.Replace (Handle, State);
         end if;
      end Release_Statement;
   end Lifetimes;

   procedure Ensure_State (DB : in out Mock_Type) is
   begin
      if DB.Handle = 0 then
         Lifetimes.Create (DB.Handle);
      end if;
   end Ensure_State;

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

   procedure Require_Open (DB : Mock_Type) is
   begin
      if not DB.Is_Open then
         raise Connection_Error with "Mock connection is closed";
      end if;
   end Require_Open;

   procedure Require_Statement (Stmt : Mock_Statement) is
   begin
      if Stmt.Handle = 0 or else not Lifetimes.Read (Stmt.Handle).Opened then
         raise Statement_Error with "Mock statement or connection is closed";
      end if;
   end Require_Statement;

   procedure Check_Fault (Handle : Natural; Point : Fault_Point) is
      State : Shared_State := Lifetimes.Read (Handle);
   begin
      if State.Faults (Point) then
         State.Faults (Point) := False;
         Lifetimes.Write (Handle, State);
         if Point = Open_Call then
            raise Connection_Error with "Mock fault: " & Fault_Point'Image (Point);
         else
            raise Database_Error with "Mock fault: " & Fault_Point'Image (Point);
         end if;
      end if;
   end Check_Fault;

   function To_Value (Item : Integer_Type) return Value_Type is
     ((Kind => Integer_Kind, Integer_Value => Item, others => <>));

   function To_Value (Item : Float_Type) return Value_Type is
     ((Kind => Real_Kind, Real_Value => Item, others => <>));

   function To_Value (Item : Decimal_Type) return Value_Type is
     ((Kind => Decimal_Kind, Decimal_Value => Item, others => <>));

   function To_Value (Item : Boolean_Type) return Value_Type is
     ((Kind => Boolean_Kind, Boolean_Value => Item, others => <>));

   function To_Value (Item : Text_Type) return Value_Type is
     ((Kind => Text_Kind, Bytes => To_Unbounded_String (Item), others => <>));

   function To_Value (Item : Time_Type) return Value_Type is
     ((Kind => Timestamp_Kind, Time_Value => Item, others => <>));

   function To_Value (Item : Binary_Type) return Value_Type is
      Bytes : String (1 .. Item'Length);
      Pos : Natural := 0;
   begin
      for Byte of Item loop
         Pos := Pos + 1;
         Bytes (Pos) := Character'Val (Byte);
      end loop;
      return (Kind => Binary_Kind, Bytes => To_Unbounded_String (Bytes), others => <>);
   end To_Value;

   function Same (Left, Right : Value_Type) return Boolean is
   begin
      if Left.Kind /= Right.Kind then
         return False;
      end if;
      case Left.Kind is
         when Null_Kind => return True;
         when Integer_Kind => return Left.Integer_Value = Right.Integer_Value;
         when Real_Kind => return Left.Real_Value = Right.Real_Value;
         when Decimal_Kind => return Left.Decimal_Value = Right.Decimal_Value;
         when Boolean_Kind => return Left.Boolean_Value = Right.Boolean_Value;
         when Timestamp_Kind => return Left.Time_Value = Right.Time_Value;
         when Text_Kind | Binary_Kind => return Left.Bytes = Right.Bytes;
      end case;
   end Same;

   procedure Expect
     (DB : in out Mock_Type; SQL : String;
      Parameters : Value_List := No_Values;
      Columns : Name_List := No_Names; Affected_Rows : Natural := 0) is
      Item : Expectation;
      State : Shared_State;
   begin
      Check_SQL (SQL);
      Ensure_State (DB);
      Item.SQL := To_Unbounded_String (SQL);
      Item.Affected := Affected_Rows;
      for V of Parameters loop
         Item.Parameters.Append (V);
      end loop;
      for Name of Columns loop
         Item.Columns.Append (Name);
      end loop;
      State := Lifetimes.Read (DB.Handle);
      if State.Pending = Natural'Last then
         raise Storage_Error with "Too many mock expectations";
      end if;
      DB.Queue.Append (Item);
      State.Pending := State.Pending + 1;
      Lifetimes.Write (DB.Handle, State);
   end Expect;

   procedure Add_Row (DB : in out Mock_Type; Values : Value_List) is
   begin
      if DB.Queue.Is_Empty then
         raise Statement_Error with "No queued mock statement";
      end if;
      declare
         Item : Expectation := DB.Queue.Last_Element;
      begin
         if Values'Length = 0 or else Values'Length /= Natural (Item.Columns.Length) then
            raise Statement_Error with "Mock row does not match column count";
         end if;
         for V of Values loop
            Item.Results.Append (V);
         end loop;
         Item.Row_Count := Item.Row_Count + 1;
         DB.Queue.Replace_Element (DB.Queue.Last_Index, Item);
      end;
   end Add_Row;

   procedure Verify (DB : Mock_Type) is
   begin
      if DB.Handle = 0 then
         return;
      end if;
      declare
         State : constant Shared_State := Lifetimes.Read (DB.Handle);
      begin
         if not DB.Queue.Is_Empty or else State.Pending /= 0 then
            raise Statement_Error with "Unfulfilled mock SQL expectations";
         end if;
         if State.Active /= 0 then
            raise Statement_Error with "Mock statements still active";
         end if;
         if State.In_Transaction then
            raise Statement_Error with "Mock transaction still open";
         end if;
         for Point in Fault_Point loop
            if State.Faults (Point) then
               raise Statement_Error with "Unused mock fault: " & Fault_Point'Image (Point);
            end if;
         end loop;
      end;
   end Verify;

   procedure Fail_Next (DB : in out Mock_Type; Point : Fault_Point) is
      State : Shared_State;
   begin
      Ensure_State (DB);
      State := Lifetimes.Read (DB.Handle);
      State.Faults (Point) := True;
      Lifetimes.Write (DB.Handle, State);
   end Fail_Next;

   overriding procedure Open (DB : in out Mock_Type) is
      State : Shared_State;
   begin
      if DB.Is_Open then
         raise Connection_Error with "Mock connection already open";
      end if;
      Ensure_State (DB);
      Check_Fault (DB.Handle, Open_Call);
      State := Lifetimes.Read (DB.Handle);
      State.Opened := True;
      Lifetimes.Write (DB.Handle, State);
   end Open;

   overriding function Is_Open (DB : Mock_Type) return Boolean is
     (DB.Handle /= 0 and then Lifetimes.Read (DB.Handle).Opened);

   overriding procedure Close (DB : in out Mock_Type) is
   begin
      if DB.Is_Open then
         declare
            State : Shared_State := Lifetimes.Read (DB.Handle);
         begin
            if State.Active /= 0 then
               raise Connection_Error with "Mock connection has active statements";
            end if;
            State.Opened := False;
            State.In_Transaction := False;
            Lifetimes.Write (DB.Handle, State);
         end;
      end if;
   end Close;

   overriding procedure Finalize (DB : in out Mock_Type) is
   begin
      if DB.Handle /= 0 then
         Lifetimes.Release_Owner (DB.Handle);
         DB.Handle := 0;
      end if;
   end Finalize;

   procedure Clear_Bindings (Stmt : in out Mock_Statement) is
   begin
      Stmt.Bindings.Clear;
      -- Set_Length alone can expose previously occupied storage again.
      -- Append explicit unbound values, including when capacity is reused.
      Stmt.Bindings.Append
        (New_Item => Binding'(Assigned => False, Item => Null_Value),
         Count => Stmt.Script.Parameters.Length);
   end Clear_Bindings;

   overriding function Prepare (DB : in out Mock_Type; SQL : String)
      return Statement_Type'Class is
   begin
      Require_Open (DB);
      Check_SQL (SQL);
      Check_Fault (DB.Handle, Prepare_Call);
      if DB.Queue.Is_Empty then
         raise Statement_Error with "Unexpected mock SQL: " & SQL;
      end if;
      if To_String (DB.Queue.First_Element.SQL) /= SQL then
         raise Statement_Error with "Mock SQL does not match expectation";
      end if;

      return Stmt : Mock_Statement do
         -- Finish potentially allocating work before registering the statement.
         Stmt.Script := DB.Queue.First_Element;
         Clear_Bindings (Stmt);
         declare
            State : Shared_State := Lifetimes.Read (DB.Handle);
         begin
            if State.Active = Natural'Last then
               raise Storage_Error with "Too many mock statements";
            end if;
            DB.Queue.Delete_First;
            State.Active := State.Active + 1;
            Lifetimes.Write (DB.Handle, State);
            Stmt.Handle := DB.Handle;
            Stmt.State := Ready;
         end;
      end return;
   end Prepare;

   overriding procedure Execute (DB : in out Mock_Type; SQL : String) is
      Stmt : Statement_Type'Class := DB.Prepare (SQL);
   begin
      Stmt.Execute;
      while Stmt.Next loop
         null;
      end loop;
   end Execute;

   overriding procedure Begin_Transaction (DB : in out Mock_Type) is
      State : Shared_State;
   begin
      Require_Open (DB);
      State := Lifetimes.Read (DB.Handle);
      if State.In_Transaction then
         raise Connection_Error with "Nested transactions are not supported";
      end if;
      Check_Fault (DB.Handle, Begin_Call);
      State.In_Transaction := True;
      Lifetimes.Write (DB.Handle, State);
   end Begin_Transaction;

   overriding procedure Commit (DB : in out Mock_Type) is
      State : Shared_State;
   begin
      Require_Open (DB);
      Check_Fault (DB.Handle, Commit_Call);
      State := Lifetimes.Read (DB.Handle);
      State.In_Transaction := False;
      Lifetimes.Write (DB.Handle, State);
   end Commit;

   overriding procedure Rollback (DB : in out Mock_Type) is
      State : Shared_State;
   begin
      Require_Open (DB);
      Check_Fault (DB.Handle, Rollback_Call);
      State := Lifetimes.Read (DB.Handle);
      State.In_Transaction := False;
      Lifetimes.Write (DB.Handle, State);
   end Rollback;

   procedure Bind_Value
     (Stmt : in out Mock_Statement; Index : Parameter_Index; Item : Value_Type) is
   begin
      Require_Statement (Stmt);
      if Stmt.State /= Ready then
         raise Statement_Error with "Reset the mock statement before binding";
      end if;
      if Index > Natural (Stmt.Bindings.Length) then
         raise Statement_Error with "Mock parameter index out of range";
      end if;
      Stmt.Bindings.Replace_Element (Index, Binding'(Assigned => True, Item => Item));
   end Bind_Value;

   overriding procedure Execute (Stmt : in out Mock_Statement) is
   begin
      Require_Statement (Stmt);
      if Stmt.State /= Ready then
         raise Statement_Error with "Reset the mock statement before executing";
      end if;
      for I in 1 .. Natural (Stmt.Bindings.Length) loop
         declare
            Actual : constant Binding := Stmt.Bindings.Element (I);
         begin
            if not Actual.Assigned then
               raise Statement_Error with "Unbound mock parameter" & Positive'Image (I);
            end if;
            if not Same (Actual.Item, Stmt.Script.Parameters.Element (I)) then
               raise Statement_Error with "Mock parameter mismatch" & Positive'Image (I);
            end if;
         end;
      end loop;
      if not Stmt.Fulfilled then
         declare
            State : Shared_State := Lifetimes.Read (Stmt.Handle);
         begin
            State.Pending := State.Pending - 1;
            Lifetimes.Write (Stmt.Handle, State);
            Stmt.Fulfilled := True;
         end;
      end if;
      -- A configured failing execution is still a fulfilled call expectation.
      Stmt.State := Failed;
      Check_Fault (Stmt.Handle, Execute_Call);
      if Stmt.Script.Columns.Is_Empty then
         Stmt.State := Exhausted;
      else
         Stmt.State := Running;
      end if;
   end Execute;

   overriding function Next (Stmt : in out Mock_Statement) return Boolean is
   begin
      Require_Statement (Stmt);
      case Stmt.State is
         when Exhausted =>
            return False;
         when Running | At_Row =>
            Stmt.State := Failed;
            Check_Fault (Stmt.Handle, Next_Call);
            if Stmt.Row >= Stmt.Script.Row_Count then
               Stmt.State := Exhausted;
               return False;
            end if;
            Stmt.Row := Stmt.Row + 1;
            Stmt.State := At_Row;
            return True;
         when others =>
            raise Statement_Error with "Execute the mock statement before fetching";
      end case;
   end Next;

   overriding procedure Reset (Stmt : in out Mock_Statement) is
   begin
      Require_Statement (Stmt);
      Stmt.State := Failed;
      Clear_Bindings (Stmt);
      Stmt.Row := 0;
      Stmt.State := Ready;
   end Reset;

   overriding procedure Close (Stmt : in out Mock_Statement) is
   begin
      if Stmt.Handle /= 0 then
         Lifetimes.Release_Statement (Stmt.Handle);
         Stmt.Handle := 0;
      end if;
      Stmt.State := Closed;
      Stmt.Bindings.Clear;
      Stmt.Script.Parameters.Clear;
      Stmt.Script.Columns.Clear;
      Stmt.Script.Results.Clear;
      Stmt.Script.SQL := Null_Unbounded_String;
   end Close;

   overriding procedure Finalize (Stmt : in out Mock_Statement) is
   begin
      Stmt.Close;
   end Finalize;

   overriding procedure Set
     (Stmt : in out Mock_Statement; Index : Parameter_Index; Value : Integer_Type) is
   begin
      Bind_Value (Stmt, Index, To_Value (Value));
   end Set;

   overriding procedure Set
     (Stmt : in out Mock_Statement; Index : Parameter_Index; Value : Float_Type) is
   begin
      Bind_Value (Stmt, Index, To_Value (Value));
   end Set;

   overriding procedure Set
     (Stmt : in out Mock_Statement; Index : Parameter_Index; Value : Decimal_Type) is
   begin
      Bind_Value (Stmt, Index, To_Value (Value));
   end Set;

   overriding procedure Set
     (Stmt : in out Mock_Statement; Index : Parameter_Index; Value : Boolean_Type) is
   begin
      Bind_Value (Stmt, Index, To_Value (Value));
   end Set;

   overriding procedure Set
     (Stmt : in out Mock_Statement; Index : Parameter_Index; Value : Text_Type) is
   begin
      Bind_Value (Stmt, Index, To_Value (Value));
   end Set;

   overriding procedure Set
     (Stmt : in out Mock_Statement; Index : Parameter_Index; Value : Time_Type) is
   begin
      Bind_Value (Stmt, Index, To_Value (Value));
   end Set;

   overriding procedure Set
     (Stmt : in out Mock_Statement; Index : Parameter_Index; Value : Binary_Type) is
   begin
      Bind_Value (Stmt, Index, To_Value (Value));
   end Set;

   overriding procedure Set_Null
     (Stmt : in out Mock_Statement; Index : Parameter_Index) is
   begin
      Bind_Value (Stmt, Index, Null_Value);
   end Set_Null;

   overriding function Column_Count (Stmt : Mock_Statement) return Natural is
   begin
      Require_Statement (Stmt);
      return Natural (Stmt.Script.Columns.Length);
   end Column_Count;

   procedure Check_Column (Stmt : Mock_Statement; Column : Column_Index) is
   begin
      if Column > Stmt.Column_Count then
         raise Statement_Error with "Mock column index out of range";
      end if;
   end Check_Column;

   overriding function Column_Name
     (Stmt : Mock_Statement; Column : Column_Index) return String is
   begin
      Check_Column (Stmt, Column);
      return To_String (Stmt.Script.Columns.Element (Column));
   end Column_Name;

   function Read_Cell (Stmt : Mock_Statement; Column : Column_Index) return Value_Type is
   begin
      Check_Column (Stmt, Column);
      if Stmt.State /= At_Row then
         raise Statement_Error with "No current mock row";
      end if;
      return Stmt.Script.Results.Element ((Stmt.Row - 1) * Stmt.Column_Count + Column);
   end Read_Cell;

   function Read_Cell
     (Stmt : Mock_Statement; Column : Column_Index; Kind : Value_Kind) return Value_Type is
      Item : constant Value_Type := Read_Cell (Stmt, Column);
   begin
      if Item.Kind /= Kind then
         raise Statement_Error with "NULL or incompatible mock result type";
      end if;
      return Item;
   end Read_Cell;

   overriding function Get
     (Stmt : Mock_Statement; Column : Column_Index) return Integer_Type is
     (Read_Cell (Stmt, Column, Integer_Kind).Integer_Value);

   overriding function Get
     (Stmt : Mock_Statement; Column : Column_Index) return Float_Type is
      Item : constant Value_Type := Read_Cell (Stmt, Column);
   begin
      case Item.Kind is
         when Real_Kind => return Item.Real_Value;
         when Integer_Kind => return Float_Type (Item.Integer_Value);
         when others => raise Statement_Error with "NULL or incompatible mock real";
      end case;
   end Get;

   overriding function Get
     (Stmt : Mock_Statement; Column : Column_Index) return Decimal_Type is
      Item : constant Value_Type := Read_Cell (Stmt, Column);
   begin
      case Item.Kind is
         when Decimal_Kind => return Item.Decimal_Value;
         when Integer_Kind => return Decimal_Type (Item.Integer_Value);
         when others => raise Statement_Error with "NULL or incompatible mock decimal";
      end case;
   exception
      when Constraint_Error =>
         raise Statement_Error with "Mock decimal outside NATDB range";
   end Get;

   overriding function Get
     (Stmt : Mock_Statement; Column : Column_Index) return Boolean_Type is
      Item : constant Value_Type := Read_Cell (Stmt, Column);
   begin
      case Item.Kind is
         when Boolean_Kind => return Item.Boolean_Value;
         when Integer_Kind =>
            case Item.Integer_Value is
               when 0 => return False;
               when 1 => return True;
               when others => raise Statement_Error with "Invalid mock Boolean";
            end case;
         when others => raise Statement_Error with "NULL or incompatible mock Boolean";
      end case;
   end Get;

   overriding function Get
     (Stmt : Mock_Statement; Column : Column_Index) return Text_Type is
     (To_String (Read_Cell (Stmt, Column, Text_Kind).Bytes));

   overriding function Get
     (Stmt : Mock_Statement; Column : Column_Index) return Time_Type is
     (Read_Cell (Stmt, Column, Timestamp_Kind).Time_Value);

   overriding function Get
     (Stmt : Mock_Statement; Column : Column_Index) return Binary_Type is
      Bytes : constant String := To_String (Read_Cell (Stmt, Column, Binary_Kind).Bytes);
      Result : Binary_Type (1 .. Ada.Streams.Stream_Element_Offset (Bytes'Length));
   begin
      for I in Result'Range loop
         Result (I) := Ada.Streams.Stream_Element (Character'Pos (Bytes (Natural (I))));
      end loop;
      return Result;
   end Get;

   overriding function Is_Null
     (Stmt : Mock_Statement; Column : Column_Index) return Boolean is
     (Read_Cell (Stmt, Column).Kind = Null_Kind);

   overriding function Affected_Rows (Stmt : Mock_Statement) return Natural is
   begin
      Require_Statement (Stmt);
      if Stmt.State /= Exhausted then
         raise Statement_Error with "Mock statement has not completed";
      end if;
      return Stmt.Script.Affected;
   end Affected_Rows;
end NATDB.Backend.Mock;
