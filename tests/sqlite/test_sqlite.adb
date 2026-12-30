with Ada.Text_IO; use Ada.Text_IO;
with NATDB.Connections; use NATDB.Connections;
with NATDB.SQLite;

procedure Test_SQLite is
   DB : NATDB.SQLite.Database_Type;

   procedure Check (OK : Boolean; Message : String) is
   begin
      if not OK then
         raise Program_Error with Message;
      end if;
   end Check;
begin
   DB.Open;
   Check (DB.Is_Open, "open");
   DB.Execute ("CREATE TABLE items (id INTEGER PRIMARY KEY, name TEXT NOT NULL)");

   declare
      Insert_Stmt : Statement_Type'Class :=
        DB.Prepare ("INSERT INTO items VALUES (?, ?)");
      Query : Statement_Type'Class :=
        DB.Prepare ("SELECT id, name FROM items ORDER BY id");
   begin
      Check (Query.Column_Count = 2, "column count");
      Check (Query.Column_Name (2) = "name", "column name");
      for I in 1 .. 3 loop
         Insert_Stmt.Set (1, Integer_Type (I));
         Insert_Stmt.Set (2, "item" & Integer'Image (I));
         Insert_Stmt.Execute;
         Check (Insert_Stmt.Affected_Rows = 1, "insert affected rows");
         Check (not Insert_Stmt.Next, "write must be done");
         Insert_Stmt.Reset;
      end loop;
      Insert_Stmt.Close;

      Query.Execute;
      for I in 1 .. 3 loop
         Check (Query.Next, "row missing");
         Check (Integer_Type'(Query.Get (1)) = Integer_Type (I), "id");
         Check (Text_Type'(Query.Get (2)) = "item" & Integer'Image (I), "name");
      end loop;
      Check (not Query.Next, "end of result");
      Check (not Query.Next, "stable end of result");
      Check (Query.Affected_Rows = 0, "select affected rows");
   end;

   declare
      Update_Stmt : Statement_Type'Class :=
        DB.Prepare ("UPDATE items SET name = name WHERE id = ?");
   begin
      Update_Stmt.Set (1, Integer_Type'(1));
      Update_Stmt.Execute;
      Check (Update_Stmt.Affected_Rows = 1, "unchanged matched row");
      Update_Stmt.Reset;
      Update_Stmt.Set (1, Integer_Type'(99));
      Update_Stmt.Execute;
      Check (Update_Stmt.Affected_Rows = 0, "unmatched row");
   end;

   DB.Begin_Transaction;
   DB.Execute ("DELETE FROM items");
   DB.Rollback;
   DB.Begin_Transaction;
   DB.Execute ("DELETE FROM items WHERE id = 3");
   DB.Commit;

   declare
      Query : Statement_Type'Class := DB.Prepare ("SELECT count(*) FROM items");
   begin
      Query.Execute;
      Check (Query.Next, "count row");
      Check (Integer_Type'(Query.Get (1)) = 2, "transaction count");
   end;

   DB.Close;
   Check (not DB.Is_Open, "close");
   Put_Line ("SQLite CRUD and transaction tests passed");
end Test_SQLite;
