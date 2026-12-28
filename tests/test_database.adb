with Ada.Text_IO; use Ada.Text_IO;
with NATDB.Backend; use NATDB.Backend;
with NATDB.Backend.Selected;

procedure Test_Database is
   DB : Selected.Database_Type;

   procedure Check (OK : Boolean; Message : String) is
   begin
      if not OK then
         raise Program_Error with Message;
      end if;
   end Check;

   procedure Exercise (Connection : in out Connection_Type'Class) is
   begin
      Check (not Connection.Is_Open, "initially closed");
      Connection.Open;
      Check (Connection.Is_Open, "class-wide Open");
      begin
         Connection.Open;
         raise Program_Error with "duplicate Open accepted";
      exception
         when Connection_Error => null;
      end;
      Check (Connection.Is_Open, "failed Open must preserve connection");
      Connection.Execute ("CREATE TABLE natdb_test (id INTEGER, name VARCHAR(100))");
      declare
         Stmt : Statement_Type'Class :=
           Connection.Prepare ("INSERT INTO natdb_test (id, name) VALUES (?, ?)");
      begin
         Stmt.Set (1, Integer_Type'(7));
         Stmt.Set (2, "NATDB");
         Stmt.Execute;
         Check (Stmt.Affected_Rows = 1, "selected-driver insertion");
      end;
      declare
         Stmt : Statement_Type'Class :=
           Connection.Prepare ("SELECT id, name FROM natdb_test WHERE id = ?");
      begin
         Stmt.Set (1, Integer_Type'(7));
         Stmt.Execute;
         Check (Stmt.Next, "selected-driver row");
         Check (Integer_Type'(Stmt.Get (1)) = 7, "selected-driver integer");
         Check (Text_Type'(Stmt.Get (2)) = "NATDB", "selected-driver text");
         Check (not Stmt.Next, "selected-driver result end");
      end;
      Connection.Execute ("DROP TABLE natdb_test");
      Connection.Close;
      Check (not Connection.Is_Open, "class-wide Close");
      Connection.Close;
      Connection.Open;
      Check (Connection.Is_Open, "class-wide reopen");
      Connection.Close;
      Check (not Connection.Is_Open, "class-wide final Close");
   end Exercise;
begin
   Exercise (DB);
   Put_Line ("Selected database conformance test passed");
end Test_Database;
