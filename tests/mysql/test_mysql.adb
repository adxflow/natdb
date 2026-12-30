with Ada.Calendar;
with Ada.Calendar.Formatting;
with Ada.Text_IO; use Ada.Text_IO;
with NATDB.Connections; use NATDB.Connections;
with NATDB.MySQL;

procedure Test_MySQL is
   use type Ada.Calendar.Time;
   DB : NATDB.MySQL.Database_Type;
   Expected_Error : exception;
   Stamp : constant Time_Type :=
     Ada.Calendar.Formatting.Time_Of
       (2026, 12, 28, 12, 34, 56, 0.123456, Time_Zone => 0);
   NUL_Text : constant Text_Type := "a" & ASCII.NUL & "b";
   Long_Text : constant Text_Type (1 .. 10000) := (others => 'x');

   procedure Check (OK : Boolean; Message : String) is
   begin
      if not OK then
         raise Program_Error with Message;
      end if;
   end Check;

   procedure Reject_SQL (SQL : String) is
   begin
      declare
         S : Statement_Type'Class := DB.Prepare (SQL);
      begin
         S.Close;
         raise Program_Error with "Invalid or multiple SQL commands accepted";
      end;
   exception
      when Database_Error | Statement_Error => null;
   end Reject_SQL;

begin
   DB.Open;
   DB.Execute ("CREATE TABLE natdb_mysql_test (id BIGINT PRIMARY KEY, payload TEXT,"
               & " stamp DATETIME(6)) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4");

   declare
      S : Statement_Type'Class :=
        DB.Prepare ("INSERT INTO natdb_mysql_test VALUES (?, ?, ?)");
   begin
      -- Reset works even before execution, and is repeatable with no result.
      S.Reset;
      S.Reset;
      S.Set (1, Integer_Type'(1));
      S.Set (2, NUL_Text);
      S.Set (3, Stamp);
      S.Execute;
      Check (S.Affected_Rows = 1, "insert count");
      S.Reset;
      S.Reset;
      begin
         S.Execute;
         raise Program_Error with "Reset retained insert bindings";
      exception
         when Statement_Error => null;
      end;
      S.Set (1, Integer_Type'(2));
      S.Set (2, Long_Text);
      S.Set (3, Stamp);
      S.Execute;
      Check (S.Affected_Rows = 1, "Rebound insert count");

      -- A native execution error must not prevent a subsequent reset.
      S.Reset;
      S.Set (1, Integer_Type'(2));
      S.Set (2, Long_Text);
      S.Set (3, Stamp);
      begin
         S.Execute;
         raise Program_Error with "Duplicate primary key accepted";
      exception
         when Database_Error => null;
      end;
      S.Reset;
      S.Set (1, Integer_Type'(3));
      S.Set (2, NUL_Text);
      S.Set (3, Stamp);
      S.Execute;
      Check (S.Affected_Rows = 1, "Reset after failed insert");
   end;
   DB.Execute ("DELETE FROM natdb_mysql_test WHERE id = 3");

   declare
      A : Statement_Type'Class :=
        DB.Prepare ("SELECT id, payload, stamp FROM natdb_mysql_test ORDER BY id");
      B : Statement_Type'Class :=
        DB.Prepare ("SELECT id FROM natdb_mysql_test WHERE id = ?");
      Update_Stmt : Statement_Type'Class :=
        DB.Prepare ("UPDATE natdb_mysql_test SET payload = payload WHERE id = ?");
   begin
      Check (A.Column_Count = 3 and then A.Column_Name (2) = "payload", "metadata");
      A.Reset;
      A.Reset;
      Check (A.Column_Count = 3, "Reset discarded prepared metadata");
      begin
         DB.Close;
         raise Program_Error with "Close accepted live statements";
      exception
         when Connection_Error => null;
      end;
      Check (DB.Is_Open, "Failed close lost connection");

      A.Execute;
      Check (A.Next, "First row");
      Check (Integer_Type'(A.Get (1)) = 1, "Integer row");
      Check (Text_Type'(A.Get (2)) = NUL_Text, "Embedded NUL lost");
      Check (Time_Type'(A.Get (3)) = Stamp, "Native DATETIME(6)");

      -- A's buffered result and B's prepared handle must be independent.
      B.Set (1, Integer_Type'(2));
      B.Execute;
      Check (B.Next and then Integer_Type'(B.Get (1)) = 2, "Independent result B");
      Check (not B.Next, "End B");
      Check (A.Next and then Integer_Type'(A.Get (1)) = 2, "Independent result A");
      Check (Text_Type'(A.Get (2)) = Long_Text, "Long text was truncated");
      Check (not A.Next and then not A.Next, "Repeated end");
      A.Close;
      A.Close;

      B.Reset;
      begin
         B.Execute;
         raise Program_Error with "Reset retained the previous parameter";
      exception
         when Statement_Error => null;
      end;
      B.Set (1, Integer_Type'(1));
      B.Execute;
      Check (B.Next and then Integer_Type'(B.Get (1)) = 1, "Reset/rebind");
      -- Reset a live result without exhausting it, then an empty result.
      B.Reset;
      B.Set (1, Integer_Type'(99));
      B.Execute;
      Check (not B.Next, "Expected empty result");
      B.Reset;
      B.Reset;
      B.Set (1, Integer_Type'(2));
      B.Execute;
      Check (B.Next and then Integer_Type'(B.Get (1)) = 2,
             "Reset after empty result");

      Update_Stmt.Set (1, Integer_Type'(1));
      Update_Stmt.Execute;
      Check (Update_Stmt.Affected_Rows = 1, "Matched unchanged UPDATE");
   end;

   declare
      S : Statement_Type'Class :=
        DB.Prepare ("SELECT id FROM natdb_mysql_test ORDER BY id");
   begin
      S.Execute;
      Check (S.Next and then Integer_Type'(S.Get (1)) = 1, "Partial result");
      S.Reset;
      S.Execute;
      Check (S.Next and then Integer_Type'(S.Get (1)) = 1, "Partial result reset");
      Check (S.Next and then Integer_Type'(S.Get (1)) = 2, "All rows after reset");
      Check (not S.Next, "Result end after reset");
   end;

   DB.Begin_Transaction;
   begin
      DB.Begin_Transaction;
      raise Program_Error with "Nested transaction accepted";
   exception
      when Connection_Error => null;
   end;
   DB.Execute ("INSERT INTO natdb_mysql_test (id) VALUES (3)");
   DB.Rollback;
   DB.Rollback;
   declare
      S : Statement_Type'Class := DB.Prepare ("SELECT COUNT(*) FROM natdb_mysql_test");
   begin
      S.Execute;
      Check (S.Next and then Integer_Type'(S.Get (1)) = 2, "Rollback");
   end;

   Reject_SQL ("SELECT FROM");
   Reject_SQL ("SELECT 1; SELECT 2");

   -- Get rejects values that cannot be represented in the native Ada types.
   declare
      S : Statement_Type'Class :=
        DB.Prepare ("SELECT CAST(18446744073709551615 AS UNSIGNED), "
                    & "CAST(1.000000001 AS DECIMAL(19,9)), 2");
   begin
      S.Execute;
      Check (S.Next, "Invalid type row");
      begin
         Check (Integer_Type'(S.Get (1)) = 0, "Unsigned overflow accepted");
         raise Program_Error with "Unsigned overflow accepted";
      exception
         when Statement_Error => null;
      end;
      begin
         Check (Decimal_Type'(S.Get (2)) = 0.0, "Decimal excess scale accepted");
         raise Program_Error with "Decimal excess scale accepted";
      exception
         when Statement_Error => null;
      end;
      begin
         Check (not Boolean_Type'(S.Get (3)), "Invalid Boolean accepted");
         raise Program_Error with "Invalid Boolean accepted";
      exception
         when Statement_Error => null;
      end;
   end;

   -- Automatic finalization must run even during exception unwinding.
   begin
      declare
         S : Statement_Type'Class := DB.Prepare ("SELECT id FROM natdb_mysql_test");
      begin
         S.Execute;
         Check (S.Next, "Unwinding row");
         raise Expected_Error;
      end;
   exception
      when Expected_Error => null;
   end;
   DB.Execute ("DROP TABLE natdb_mysql_test");
   DB.Close;
   DB.Close;

   Put_Line ("MySQL native types, transactions and lifetime tests passed");
end Test_MySQL;
