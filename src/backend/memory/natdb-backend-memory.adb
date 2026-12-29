with Ada.Containers.Ordered_Maps;
with NATDB.Backend.Memory.Executor;
with NATDB.Backend.Memory.Parser;
with NATDB.Backend.Memory.Persistence;
with NATDB.Backend.Memory.Values;

package body NATDB.Backend.Memory is
   type Connection_State is record
      Owner : Boolean := True;
      Active : Natural := 0;
      In_Transaction : Boolean := False;
      Filename : Unbounded_String;
      Busy : Boolean := False;
      Dirty : Boolean := False;
      Snapshot_Dirty : Boolean := False;
      Tables, Snapshot : Table_Vectors.Vector;
   end record;
   package State_Maps is new Ada.Containers.Ordered_Maps (Natural, Connection_State);

   -- Connection and statement share a stable, never-reused token, not an
   -- access to a limited Ada stack object. Finalizing the owner invalidates
   -- all outstanding statements. This is not a backend selection registry.
   protected Connections is
      procedure Open (Handle : out Natural; Filename : Unbounded_String);
      procedure Loaded (Handle : Natural; Tables : in out Table_Vectors.Vector;
                        Exists : Boolean);
      function Is_Open (Handle : Natural) return Boolean;
      procedure Prepare_Save (Handle : Natural; Closing : Boolean;
                              Filename : out Unbounded_String;
                              Tables : out Table_Vectors.Vector; Needed : out Boolean);
      procedure Complete_Save (Handle : Natural; Closing : Boolean);
      procedure Cancel_Save (Handle : Natural);
      procedure Release_Owner (Handle : Natural);
      procedure Attach (Handle : Natural);
      procedure Detach (Handle : Natural);
      procedure Begin_Transaction (Handle : Natural);
      procedure Rollback (Handle : Natural);
      procedure Run (Handle : Natural; Cmd : Command_Type;
                     Bindings : Value_Vectors.Vector; Results : out Result_Type);
   private
      States : State_Maps.Map;
      Last_Id : Natural := 0;
   end Connections;

   protected body Connections is
      procedure Open (Handle : out Natural; Filename : Unbounded_String) is
      begin
         if Length (Filename) /= 0 then
            for S of States loop
               if S.Owner and then S.Filename = Filename then
                  raise Connection_Error with "Memory database already open: " & To_String (Filename);
               end if;
            end loop;
         end if;
         if Last_Id = Natural'Last then
            raise Connection_Error with "Memory connection identifiers exhausted";
         end if;
         Last_Id := Last_Id + 1;
         States.Insert (Last_Id, Connection_State'
           (Filename => Filename, Busy => Length (Filename) /= 0, others => <>));
         Handle := Last_Id;
      end Open;

      procedure Loaded (Handle : Natural; Tables : in out Table_Vectors.Vector;
                        Exists : Boolean) is
         S : constant State_Maps.Reference_Type := States.Reference (Handle);
      begin
         S.Tables.Move (Tables);
         S.Dirty := not Exists;
         S.Busy := False;
      end Loaded;

      function Is_Open (Handle : Natural) return Boolean is
      begin
         if Handle = 0 or else not States.Contains (Handle) then
            return False;
         end if;
         return States.Constant_Reference (Handle).Owner;
      end Is_Open;

      -- Reserve connection state and copy only the snapshot that must be
      -- saved. The caller does potentially blocking I/O outside this object.
      procedure Prepare_Save (Handle : Natural; Closing : Boolean;
                              Filename : out Unbounded_String;
                              Tables : out Table_Vectors.Vector; Needed : out Boolean) is
      begin
         if not Is_Open (Handle) then
            raise Connection_Error with "Memory connection is closed";
         end if;
         declare
            S : constant State_Maps.Reference_Type := States.Reference (Handle);
         begin
            if S.Busy then
               raise Connection_Error with "Memory connection is busy";
            elsif Closing and then S.Active /= 0 then
               raise Connection_Error with "Memory connection has live statements";
            elsif not Closing and then not S.In_Transaction then
               raise Database_Error with "No active transaction";
            end if;
            Filename := S.Filename;
            -- Close rolls back an unfinished transaction; preserve any
            -- previously accepted but still unsaved changes in Snapshot.
            Needed := Length (Filename) /= 0 and then
              (if Closing and then S.In_Transaction then S.Snapshot_Dirty else S.Dirty);
            if Needed then
               Tables := (if Closing and then S.In_Transaction then S.Snapshot else S.Tables);
            end if;
            S.Busy := True;
         end;
      end Prepare_Save;

      procedure Complete_Save (Handle : Natural; Closing : Boolean) is
      begin
         if Closing then
            States.Delete (Handle);
         else
            declare
               S : constant State_Maps.Reference_Type := States.Reference (Handle);
            begin
               S.Snapshot.Clear;
               S.Snapshot_Dirty := False;
               S.In_Transaction := False;
               S.Dirty := False;
               S.Busy := False;
            end;
         end if;
      end Complete_Save;

      procedure Cancel_Save (Handle : Natural) is
         S : constant State_Maps.Reference_Type := States.Reference (Handle);
      begin
         S.Busy := False;
      end Cancel_Save;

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
            if S.Busy then
               raise Connection_Error with "Memory connection is busy";
            end if;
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
            if S.Busy then
               raise Connection_Error with "Memory connection is busy";
            elsif S.In_Transaction then
               raise Database_Error with "Nested transactions are not supported";
            end if;
            declare
               Copy : Table_Vectors.Vector := S.Tables;
            begin
               S.Snapshot.Move (Copy);
            end;
            S.Snapshot_Dirty := S.Dirty;
            S.In_Transaction := True;
         end;
      end Begin_Transaction;

      procedure Rollback (Handle : Natural) is
      begin
         if not Is_Open (Handle) then
            raise Connection_Error with "Memory connection is closed";
         end if;
         declare
            S : constant State_Maps.Reference_Type := States.Reference (Handle);
         begin
            if S.Busy then
               raise Connection_Error with "Memory connection is busy";
            end if;
            if S.In_Transaction then
               S.Tables.Move (S.Snapshot);
               S.Dirty := S.Snapshot_Dirty;
               S.Snapshot_Dirty := False;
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
            if S.Busy then
               raise Statement_Error with "Memory connection is busy";
            end if;
            Executor.Run (S.Tables, Cmd, Bindings, Results);
            if Length (S.Filename) /= 0 and then
              (Cmd.Kind in Create_Table | Drop_Table or else
               (Cmd.Kind in Insert_Row | Update_Rows | Delete_Rows and then Results.Affected /= 0))
            then
               S.Dirty := True;
            end if;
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
      Connections.Open (DB.Handle, Null_Unbounded_String);
   end Open;

   procedure Open (DB : in out Database_Type; Filename : String) is
      Handle : Natural := 0;
      Tables : Table_Vectors.Vector;
      Exists : Boolean;
   begin
      if DB.Is_Open then
         raise Connection_Error with "Memory connection already open";
      end if;
      declare
         Name : constant String := Persistence.Path (Filename);
      begin
         Connections.Open (Handle, To_Unbounded_String (Name));
         begin
            Persistence.Load (Name, Tables, Exists);
            Connections.Loaded (Handle, Tables, Exists);
         exception
            when others =>
               Connections.Release_Owner (Handle);
               raise;
         end;
      end;
      DB.Handle := Handle;
   end Open;

   -- Explicit Commit and Close are the file-mode save boundaries.
   -- On failure retain the connection and transaction so callers may retry.
   procedure Finish (Handle : Natural; Closing : Boolean) is
      Name : Unbounded_String;
      Tables : Table_Vectors.Vector;
      Needed : Boolean;
   begin
      Connections.Prepare_Save (Handle, Closing, Name, Tables, Needed);
      begin
         if Needed then
            Persistence.Save (To_String (Name), Tables);
         end if;
      exception
         when others =>
            Connections.Cancel_Save (Handle);
            raise;
      end;
      Connections.Complete_Save (Handle, Closing);
   end Finish;

   overriding function Is_Open (DB : Database_Type) return Boolean is
     (Connections.Is_Open (DB.Handle));

   overriding procedure Close (DB : in out Database_Type) is
   begin
      if DB.Handle /= 0 then
         Finish (DB.Handle, Closing => True);
         DB.Handle := 0;
      end if;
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
      Finish (DB.Handle, Closing => False);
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
      declare
         Row : constant Row_Vectors.Constant_Reference_Type :=
           Stmt.Results.Rows.Constant_Reference (Stmt.Row);
      begin
         return Row.Element (Column);
      end;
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
