with Ada.Containers.Ordered_Maps;
with NATDB.Backend.Memory.Executor;
with NATDB.Backend.Memory.Parser;
with NATDB.Backend.Memory.Values;

package body NATDB.Backend.Memory is
   type Connection_State is record
      Owner : Boolean := True;
      Active : Natural := 0;
      In_Transaction : Boolean := False;
      Tables, Snapshot : Table_Vectors.Vector;
   end record;
   package State_Maps is new Ada.Containers.Ordered_Maps (Natural, Connection_State);

   -- Connection and statement share a stable, never-reused token, not an
   -- access to a limited Ada stack object. Finalizing the owner invalidates
   -- all outstanding statements. This is not a backend selection registry.
   protected Connections is
      procedure Open (Handle : out Natural);
      function Is_Open (Handle : Natural) return Boolean;
      procedure Close (Handle : Natural);
      procedure Release_Owner (Handle : Natural);
      procedure Attach (Handle : Natural);
      procedure Detach (Handle : Natural);
      procedure Begin_Transaction (Handle : Natural);
      procedure Commit (Handle : Natural);
      procedure Rollback (Handle : Natural);
      procedure Run (Handle : Natural; Cmd : Command_Type;
                     Bindings : Value_Vectors.Vector; Results : out Result_Type);
   private
      States : State_Maps.Map;
      Last_Id : Natural := 0;
   end Connections;

   protected body Connections is
      procedure Open (Handle : out Natural) is
      begin
         if Last_Id = Natural'Last then
            raise Connection_Error with "Memory connection identifiers exhausted";
         end if;
         Last_Id := Last_Id + 1;
         States.Insert (Last_Id, Connection_State'(others => <>));
         Handle := Last_Id;
      end Open;

      function Is_Open (Handle : Natural) return Boolean is
      begin
         if Handle = 0 or else not States.Contains (Handle) then
            return False;
         end if;
         return States.Constant_Reference (Handle).Owner;
      end Is_Open;

      procedure Close (Handle : Natural) is
      begin
         if not Is_Open (Handle) then
            return;
         end if;
         if States.Constant_Reference (Handle).Active /= 0 then
            raise Connection_Error with "Memory connection has live statements";
         end if;
         States.Delete (Handle);
      end Close;

      procedure Release_Owner (Handle : Natural) is
         Remove : Boolean;
      begin
         if not States.Contains (Handle) then
            return;
         end if;
         declare
            S : constant State_Maps.Reference_Type := States.Reference (Handle);
         begin
            S.Owner := False;
            S.Tables.Clear;
            S.Snapshot.Clear;
            S.In_Transaction := False;
            Remove := S.Active = 0;
         end;
         if Remove then
            States.Delete (Handle);
         end if;
      end Release_Owner;

      procedure Attach (Handle : Natural) is
      begin
         if not Is_Open (Handle) then
            raise Connection_Error with "Memory connection is closed";
         end if;
         declare
            S : constant State_Maps.Reference_Type := States.Reference (Handle);
         begin
            S.Active := S.Active + 1;
         end;
      end Attach;

      procedure Detach (Handle : Natural) is
         Remove : Boolean;
      begin
         if not States.Contains (Handle) then
            return;
         end if;
         declare
            S : constant State_Maps.Reference_Type := States.Reference (Handle);
         begin
            S.Active := S.Active - 1;
            Remove := S.Active = 0 and not S.Owner;
         end;
         if Remove then
            States.Delete (Handle);
         end if;
      end Detach;

      procedure Begin_Transaction (Handle : Natural) is
      begin
         if not Is_Open (Handle) then
            raise Connection_Error with "Memory connection is closed";
         end if;
         declare
            S : constant State_Maps.Reference_Type := States.Reference (Handle);
         begin
            if S.In_Transaction then
               raise Database_Error with "Nested transactions are not supported";
            end if;
            declare
               Copy : Table_Vectors.Vector := S.Tables;
            begin
               S.Snapshot.Move (Copy);
            end;
            S.In_Transaction := True;
         end;
      end Begin_Transaction;

      procedure Commit (Handle : Natural) is
      begin
         if not Is_Open (Handle) then
            raise Connection_Error with "Memory connection is closed";
         end if;
         declare
            S : constant State_Maps.Reference_Type := States.Reference (Handle);
         begin
            if not S.In_Transaction then
               raise Database_Error with "No active transaction";
            end if;
            S.Snapshot.Clear;
            S.In_Transaction := False;
         end;
      end Commit;

      procedure Rollback (Handle : Natural) is
      begin
         if not Is_Open (Handle) then
            raise Connection_Error with "Memory connection is closed";
         end if;
         declare
            S : constant State_Maps.Reference_Type := States.Reference (Handle);
         begin
            if S.In_Transaction then
               S.Tables.Move (S.Snapshot);
               S.In_Transaction := False;
            end if;
         end;
      end Rollback;

      procedure Run (Handle : Natural; Cmd : Command_Type;
                     Bindings : Value_Vectors.Vector; Results : out Result_Type) is
      begin
         if not Is_Open (Handle) then
            raise Statement_Error with "Memory statement or connection is closed";
         end if;
         declare
            S : constant State_Maps.Reference_Type := States.Reference (Handle);
         begin
            Executor.Run (S.Tables, Cmd, Bindings, Results);
         end;
      end Run;
   end Connections;

   procedure Require_Open (DB : Database_Type) is
   begin
      if not DB.Is_Open then
         raise Connection_Error with "Memory connection is closed";
      end if;
   end Require_Open;

   procedure Require_Statement (Stmt : Memory_Statement) is
   begin
      if Stmt.State = Closed or else not Connections.Is_Open (Stmt.Handle) then
         raise Statement_Error with "Memory statement or connection is closed";
      end if;
   end Require_Statement;

   overriding procedure Open (DB : in out Database_Type) is
   begin
      if DB.Is_Open then
         raise Connection_Error with "Memory connection already open";
      end if;
      Connections.Open (DB.Handle);
   end Open;

   overriding function Is_Open (DB : Database_Type) return Boolean is
     (Connections.Is_Open (DB.Handle));

   overriding procedure Close (DB : in out Database_Type) is
   begin
      Connections.Close (DB.Handle);
      DB.Handle := 0;
   end Close;

   overriding procedure Finalize (DB : in out Database_Type) is
   begin
      Connections.Release_Owner (DB.Handle);
      DB.Handle := 0;
   exception
      when others => null;
   end Finalize;

   overriding function Prepare (DB : in out Database_Type; SQL : String)
      return Statement_Type'Class is
   begin
      Require_Open (DB);
      return Stmt : Memory_Statement do
         Stmt.Command := Parser.Parse (SQL);
         for J in 1 .. Stmt.Command.Parameter_Count loop
            Stmt.Bindings.Append (Unbound_Value);
         end loop;
         Connections.Attach (DB.Handle);
         Stmt.Handle := DB.Handle;
         Stmt.State := Ready;
      end return;
   end Prepare;

   overriding procedure Execute (DB : in out Database_Type; SQL : String) is
      Stmt : Statement_Type'Class := DB.Prepare (SQL);
   begin
      Stmt.Execute;
   end Execute;

   overriding procedure Begin_Transaction (DB : in out Database_Type) is
   begin
      Connections.Begin_Transaction (DB.Handle);
   end Begin_Transaction;

   overriding procedure Commit (DB : in out Database_Type) is
   begin
      Connections.Commit (DB.Handle);
   end Commit;

   overriding procedure Rollback (DB : in out Database_Type) is
   begin
      Connections.Rollback (DB.Handle);
   end Rollback;

   procedure Clear_Results (Stmt : in out Memory_Statement) is
   begin
      Stmt.Results.Rows.Clear;
      Stmt.Results.Columns.Clear;
      Stmt.Results.Affected := 0;
      Stmt.Row := 0;
   end Clear_Results;

   overriding procedure Execute (Stmt : in out Memory_Statement) is
   begin
      Require_Statement (Stmt);
      if Stmt.State /= Ready then
         raise Statement_Error with "Reset statement before executing";
      end if;
      begin
         Connections.Run (Stmt.Handle, Stmt.Command, Stmt.Bindings, Stmt.Results);
         Stmt.State :=
           (if Stmt.Results.Rows.Is_Empty then Exhausted else Running);
      exception
         when others =>
            Clear_Results (Stmt);
            Stmt.State := Failed;
            raise;
      end;
   end Execute;

   overriding function Next (Stmt : in out Memory_Statement) return Boolean is
   begin
      Require_Statement (Stmt);
      case Stmt.State is
         when Ready | Failed => raise Statement_Error with "Statement not executed successfully";
         when Exhausted => return False;
         when Running | At_Row =>
            if Stmt.Row = Natural (Stmt.Results.Rows.Length) then
               Stmt.State := Exhausted;
               return False;
            end if;
            Stmt.Row := Stmt.Row + 1;
            Stmt.State := At_Row;
            return True;
         when Closed => raise Statement_Error with "Statement is closed";
      end case;
   end Next;

   overriding procedure Reset (Stmt : in out Memory_Statement) is
   begin
      Require_Statement (Stmt);
      Clear_Results (Stmt);
      for J in Stmt.Bindings.First_Index .. Stmt.Bindings.Last_Index loop
         Stmt.Bindings.Replace_Element (J, Unbound_Value);
      end loop;
      Stmt.State := Ready;
   end Reset;

   overriding procedure Close (Stmt : in out Memory_Statement) is
   begin
      if Stmt.Handle /= 0 then
         Connections.Detach (Stmt.Handle);
         Stmt.Handle := 0;
      end if;
      Stmt.State := Closed;
      Clear_Results (Stmt);
      Stmt.Bindings.Clear;
      Stmt.Command := (others => <>);
   end Close;

   overriding procedure Finalize (Stmt : in out Memory_Statement) is
   begin
      Stmt.Close;
   exception
      when others => null;
   end Finalize;

   procedure Bind (Stmt : in out Memory_Statement; Index : Parameter_Index;
                   Item : Value_Type) is
   begin
      Require_Statement (Stmt);
      if Stmt.State /= Ready then
         raise Statement_Error with "Parameter binding requires a ready statement";
      elsif Index > Natural (Stmt.Bindings.Length) then
         raise Statement_Error with "Parameter index out of range";
      end if;
      Stmt.Bindings.Replace_Element (Index, Item);
   end Bind;

   function Cell (Stmt : Memory_Statement; Column : Column_Index) return Value_Type is
   begin
      Require_Statement (Stmt);
      if Stmt.State /= At_Row then
         raise Statement_Error with "No current result row";
      elsif Column > Natural (Stmt.Results.Columns.Length) then
         raise Statement_Error with "Column index out of range";
      end if;
      return Stmt.Results.Rows.Element (Stmt.Row).Element (Column);
   end Cell;

   overriding procedure Set
     (Stmt : in out Memory_Statement; Index : Parameter_Index; Value : Integer_Type) is
   begin
      Bind (Stmt, Index, Values.Make (Value));
   end Set;

   overriding function Get
     (Stmt : Memory_Statement; Column : Column_Index) return Integer_Type is
     (Values.Read_Integer (Cell (Stmt, Column)));

   overriding procedure Set
     (Stmt : in out Memory_Statement; Index : Parameter_Index; Value : Float_Type) is
   begin
      Bind (Stmt, Index, Values.Make (Value));
   end Set;

   overriding function Get
     (Stmt : Memory_Statement; Column : Column_Index) return Float_Type is
     (Values.Read_Float (Cell (Stmt, Column)));

   overriding procedure Set
     (Stmt : in out Memory_Statement; Index : Parameter_Index; Value : Decimal_Type) is
   begin
      Bind (Stmt, Index, Values.Make (Value));
   end Set;

   overriding function Get
     (Stmt : Memory_Statement; Column : Column_Index) return Decimal_Type is
     (Values.Read_Decimal (Cell (Stmt, Column)));

   overriding procedure Set
     (Stmt : in out Memory_Statement; Index : Parameter_Index; Value : Boolean_Type) is
   begin
      Bind (Stmt, Index, Values.Make (Value));
   end Set;

   overriding function Get
     (Stmt : Memory_Statement; Column : Column_Index) return Boolean_Type is
     (Values.Read_Boolean (Cell (Stmt, Column)));

   overriding procedure Set
     (Stmt : in out Memory_Statement; Index : Parameter_Index; Value : Text_Type) is
   begin
      Bind (Stmt, Index, Values.Make (Value));
   end Set;

   overriding function Get
     (Stmt : Memory_Statement; Column : Column_Index) return Text_Type is
     (Values.Read_Text (Cell (Stmt, Column)));

   overriding procedure Set
     (Stmt : in out Memory_Statement; Index : Parameter_Index; Value : Time_Type) is
   begin
      Bind (Stmt, Index, Values.Make (Value));
   end Set;

   overriding function Get
     (Stmt : Memory_Statement; Column : Column_Index) return Time_Type is
     (Values.Read_Time (Cell (Stmt, Column)));

   overriding procedure Set
     (Stmt : in out Memory_Statement; Index : Parameter_Index; Value : Binary_Type) is
   begin
      Bind (Stmt, Index, Values.Make (Value));
   end Set;

   overriding function Get
     (Stmt : Memory_Statement; Column : Column_Index) return Binary_Type is
     (Values.Read_Binary (Cell (Stmt, Column)));

   overriding procedure Set_Null
     (Stmt : in out Memory_Statement; Index : Parameter_Index) is
   begin
      Bind (Stmt, Index, Null_Value);
   end Set_Null;

   overriding function Is_Null (Stmt : Memory_Statement; Column : Column_Index) return Boolean is
     (Cell (Stmt, Column).Kind = Null_Kind);

   overriding function Column_Count (Stmt : Memory_Statement) return Natural is
   begin
      Require_Statement (Stmt);
      return Natural (Stmt.Results.Columns.Length);
   end Column_Count;

   overriding function Column_Name (Stmt : Memory_Statement; Column : Column_Index) return String is
   begin
      Require_Statement (Stmt);
      if Column > Natural (Stmt.Results.Columns.Length) then
         raise Statement_Error with "Column index out of range";
      end if;
      return To_String (Stmt.Results.Columns.Element (Column));
   end Column_Name;

   overriding function Affected_Rows (Stmt : Memory_Statement) return Natural is
   begin
      Require_Statement (Stmt);
      return Stmt.Results.Affected;
   end Affected_Rows;
end NATDB.Backend.Memory;
