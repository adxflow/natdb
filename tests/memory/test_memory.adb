with Ada.Text_IO; use Ada.Text_IO;
with NATDB.Connections; use NATDB.Connections;
with NATDB.Memory;

procedure Test_Memory is
   DB, Other : NATDB.Memory.Database_Type;

   procedure Check (OK : Boolean; Message : String) is
   begin
      if not OK then
         raise Program_Error with Message;
      end if;
   end Check;

   procedure Reject (SQL : String) is
   begin
      DB.Execute (SQL);
      raise Program_Error with "Unexpected SQL success: " & SQL;
   exception
      when Statement_Error => null;
   end Reject;

   function Count (SQL : String) return Integer_Type is
      Stmt : Statement_Type'Class := DB.Prepare (SQL);
      Value : Integer_Type;
   begin
      Stmt.Execute;
      Check (Stmt.Next, "COUNT result missing");
      Value := Stmt.Get (1);
      Check (not Stmt.Next and then not Stmt.Next, "COUNT has extra rows");
      return Value;
   end Count;

   procedure Expect_Count (Where_Clause : String; N : Integer_Type) is
   begin
      Check (Count ("SELECT COUNT(*) FROM people " & Where_Clause) = N, Where_Clause);
   end Expect_Count;

   procedure Exercise_Statement is
      Stmt : Statement_Type'Class :=
        DB.Prepare ("INSERT INTO people (id, name, balance, active) VALUES (?, ?, ?, ?)");
      procedure Bind_All (Id : Integer_Type) is
      begin
         Stmt.Set (1, Id);
         Stmt.Set (2, "Ada");
         Stmt.Set (3, Decimal_Type'(7.12345678));
         Stmt.Set (4, True);
      end Bind_All;
   begin
      begin
         if Stmt.Next then
            null;
         end if;
         raise Program_Error with "Next accepted unexecuted statement";
      exception
         when Statement_Error => null;
      end;
      begin
         Stmt.Set (5, "extra");
         raise Program_Error with "Out-of-range parameter accepted";
      exception
         when Statement_Error => null;
      end;
      Bind_All (1);
      Stmt.Execute;
      Check (Stmt.Affected_Rows = 1 and then not Stmt.Next, "Insert lifecycle");
      begin
         Stmt.Execute;
         raise Program_Error with "Execute accepted without Reset";
      exception
         when Statement_Error => null;
      end;
      Stmt.Reset;
      Check (Stmt.Affected_Rows = 0 and Stmt.Column_Count = 0, "Reset metadata");
      Stmt.Set (1, Integer_Type'(2));
      begin
         Stmt.Execute;
         raise Program_Error with "Unbound parameters accepted";
      exception
         when Statement_Error => null;
      end;
      Stmt.Reset;
      Bind_All (2);
      Stmt.Execute;
      begin
         DB.Close;
         raise Program_Error with "Connection closed with live statement";
      exception
         when Connection_Error => null;
      end;
      Check (DB.Is_Open, "Failed Close lost database");
      Stmt.Close;
      Stmt.Close;
      begin
         Stmt.Reset;
         raise Program_Error with "Closed statement reset";
      exception
         when Statement_Error => null;
      end;
   end Exercise_Statement;

   procedure Exercise_References is
   begin
      DB.Execute ("CREATE TABLE ref_keys (k VARCHAR(20) PRIMARY KEY, "
                  & "a INTEGER NOT NULL, b INTEGER NOT NULL, flag BOOLEAN)");
      DB.Execute ("INSERT INTO ref_keys VALUES ('a', 1, 2, TRUE)");
      DB.Execute ("INSERT INTO ref_keys VALUES ('b', 2, 1, TRUE)");

      -- A later row raises during predicate evaluation; even a matching
      -- earlier row must survive a failed DELETE.
      Reject ("DELETE FROM ref_keys WHERE flag = a");
      Check (Count ("SELECT COUNT(*) FROM ref_keys") = 2,
             "Failed DELETE changed the live rows");

      DB.Begin_Transaction;
      DB.Execute ("UPDATE ref_keys SET k = 'c', a = b, b = a WHERE k = 'a'");
      Reject ("UPDATE ref_keys SET k = 'c', a = 99 WHERE k = 'b'");
      Reject ("INSERT INTO ref_keys VALUES ('c', 5, 6, FALSE)");
      Reject ("INSERT INTO ref_keys (k, b) VALUES ('d', 1)");
      DB.Execute ("INSERT INTO ref_keys VALUES ('d', 3, 4, FALSE)");
      DB.Commit;
      Check (Count ("SELECT COUNT(*) FROM ref_keys WHERE k = 'c' AND a = 2 AND b = 1") = 1,
             "UPDATE did not read original column values");
      Check (Count ("SELECT COUNT(*) FROM ref_keys WHERE k = 'b' AND a = 2") = 1,
             "Failed key UPDATE changed a non-key column");
      Check (Count ("SELECT COUNT(*) FROM ref_keys") = 3,
             "Failed INSERT or UPDATE affected the transaction");

      DB.Begin_Transaction;
      DB.Execute ("DELETE FROM ref_keys WHERE k = 'd'");
      DB.Execute ("UPDATE ref_keys SET a = 99");
      DB.Rollback;
      Check (Count ("SELECT COUNT(*) FROM ref_keys WHERE a = 99") = 0,
             "Rollback lost original values");
      Check (Count ("SELECT COUNT(*) FROM ref_keys") = 3,
             "Rollback lost deleted row");

      declare
         Query : Statement_Type'Class :=
           DB.Prepare ("SELECT * FROM ref_keys ORDER BY k DESC");
      begin
         Query.Execute;
         -- Result data must not borrow references into the live catalog.
         DB.Execute ("DROP TABLE ref_keys");
         Check (Query.Next and then Text_Type'(Query.Get (1)) = "d"
                and then Integer_Type'(Query.Get (2)) = 3,
                "Detached SELECT lost first row after DROP");
         Check (Query.Next and then Text_Type'(Query.Get (1)) = "c"
                and then Integer_Type'(Query.Get (3)) = 1,
                "Detached SELECT lost second row after DROP");
         Check (Query.Next and then Text_Type'(Query.Get (1)) = "b"
                and then Boolean_Type'(Query.Get (4)),
                "Detached SELECT lost third row after DROP");
         Check (not Query.Next, "Detached SELECT extra row");
      end;
      Reject ("SELECT * FROM ref_keys");
   end Exercise_References;

   -- This deliberately violates the normal connection-outlives-statement
   -- rule to verify defensive invalidation without a dangling Ada pointer.
   function Orphan return Statement_Type'Class is
      Local : NATDB.Memory.Database_Type;
   begin
      Local.Open;
      Local.Execute ("CREATE TABLE t (x INTEGER)");
      return Local.Prepare ("SELECT x FROM t");
   end Orphan;

begin
   DB.Open;
   Other.Open;
   DB.Execute ("CREATE TABLE people (id INTEGER PRIMARY KEY, name VARCHAR(20) NOT NULL, "
               & "balance DECIMAL(18,8), active BOOLEAN)");
   Other.Execute ("CREATE TABLE people (id INTEGER)");
   Exercise_Statement;
   DB.Execute ("INSERT INTO people VALUES (3, 'Bob', -0.00000001, FALSE)");
   DB.Execute ("INSERT INTO people (name, id) VALUES ('Nulls', 4)");
   DB.Execute ("INSERT INTO people VALUES (5, 'Bob', 0.00000000, TRUE)");
   Expect_Count ("", 5);
   Exercise_References;
   Expect_Count ("", 5); -- Other tables were not affected.

   -- SQL three-valued predicates and precedence.
   Expect_Count ("WHERE balance = NULL", 0);
   Expect_Count ("WHERE NOT (balance = NULL)", 0);
   Expect_Count ("WHERE balance IS NULL", 1);
   Expect_Count ("WHERE balance IS NOT NULL", 4);
   Expect_Count ("WHERE id = 1 OR id = 2 AND id = 3", 1);
   Expect_Count ("WHERE (id = 1 OR id = 2) AND id = 3", 0);
   Expect_Count ("WHERE balance = NULL OR id = 1", 1);
   Expect_Count ("WHERE balance = NULL AND id = 1", 0);
   Expect_Count ("WHERE NOT (balance = NULL AND id = 99)", 5);
   Expect_Count ("WHERE balance > -1 AND balance <= 7.12345678 AND active = TRUE", 3);
   Expect_Count ("WHERE balance <> 7.12345678", 2);

   declare
      Stmt : Statement_Type'Class :=
        DB.Prepare ("SELECT id AS person_id, name FROM people ORDER BY name DESC, id ASC");
   begin
      Stmt.Execute;
      Check (Stmt.Column_Count = 2 and Stmt.Column_Name (1) = "PERSON_ID", "alias metadata");
      begin
         Check (Integer_Type'(Stmt.Get (1)) = 0, "Read before Next");
         raise Program_Error with "Read before Next accepted";
      exception
         when Statement_Error => null;
      end;
      Check (Stmt.Next and then Integer_Type'(Stmt.Get (1)) = 4, "ORDER BY Nulls");
      Check (Stmt.Next and then Integer_Type'(Stmt.Get (1)) = 3, "ORDER BY Bob 1");
      Check (Stmt.Next and then Integer_Type'(Stmt.Get (1)) = 5, "ORDER BY Bob 2");
      Check (Stmt.Next and then Integer_Type'(Stmt.Get (1)) = 1, "ORDER BY Ada 1");
      Check (Stmt.Next and then Integer_Type'(Stmt.Get (1)) = 2, "ORDER BY Ada 2");
      Check (not Stmt.Next, "ORDER BY end");
      begin
         Check (Integer_Type'(Stmt.Get (1)) = 0, "Read after exhaustion");
         raise Program_Error with "Read after exhaustion accepted";
      exception
         when Statement_Error => null;
      end;
   end;
   declare
      Stmt : Statement_Type'Class := DB.Prepare ("SELECT DISTINCT name FROM people ORDER BY name");
   begin
      Stmt.Execute;
      Check (Stmt.Next and then Text_Type'(Stmt.Get (1)) = "Ada", "distinct Ada");
      Check (Stmt.Next and then Text_Type'(Stmt.Get (1)) = "Bob", "distinct Bob");
      Check (Stmt.Next and then Text_Type'(Stmt.Get (1)) = "Nulls", "distinct Nulls");
      Check (not Stmt.Next, "distinct end");
   end;

   Reject ("INSERT INTO people (id, name) VALUES (1, 'Duplicate')");
   Reject ("INSERT INTO people (id) VALUES (6)");
   Reject ("INSERT INTO people (id, name) VALUES (6, 'Name longer than twenty bytes')");
   Reject ("INSERT INTO people (id, name, balance) VALUES (6, 'x', 1.123456789)");
   Reject ("INSERT INTO people (id, id, name) VALUES (6, 7, 'x')");
   Reject ("UPDATE people SET id = 99"); -- would duplicate a key across several rows
   Reject ("UPDATE people SET name = NULL WHERE id = 2");
   Reject ("UPDATE people SET name = 'x', balance = 'bad' WHERE id = 2");
   Expect_Count ("WHERE name = 'Ada'", 2);
   Expect_Count ("WHERE id = 99", 0);
   Expect_Count ("", 5);

   -- Type mismatches fail before scanning rows.
   Reject ("DELETE FROM people WHERE id = 1 OR balance = 'bad'");
   Expect_Count ("", 5);

   -- Conversion of id 1 to Boolean succeeds, id 2 fails: even the earlier
   -- successfully modified candidate row must not be published.
   Reject ("UPDATE people SET name = 'Changed', active = id WHERE id <= 2");
   Expect_Count ("WHERE name = 'Ada'", 2);
   Expect_Count ("WHERE name = 'Changed'", 0);
   Expect_Count ("WHERE balance = .00000000", 1);
   Expect_Count ("WHERE balance < +1.", 2);
   Reject ("SELECT id FROM people WHERE balance = 7.12345678e0");

   declare
      Stmt : Statement_Type'Class := DB.Prepare ("UPDATE people SET name = name WHERE id <= 2");
   begin
      Stmt.Execute;
      Check (Stmt.Affected_Rows = 2, "Matched unchanged UPDATE count");
   end;
   DB.Begin_Transaction;
   begin
      DB.Begin_Transaction;
      raise Program_Error with "Nested transaction accepted";
   exception
      when Database_Error => null;
   end;
   DB.Execute ("UPDATE people SET name = 'Changed'");
   DB.Execute ("DELETE FROM people WHERE id = 1");
   DB.Execute ("CREATE TABLE temporary_table (x INTEGER)");
   DB.Execute ("DROP TABLE people");
   DB.Rollback;
   Expect_Count ("WHERE name = 'Ada'", 2);
   Expect_Count ("", 5);
   Reject ("SELECT x FROM temporary_table");
   DB.Rollback;
   DB.Begin_Transaction;
   DB.Execute ("DELETE FROM people WHERE id = 5");
   DB.Commit;
   Expect_Count ("", 4);

   -- Quoted names, escaped quotes, non-one-based SQL, comments and literal markers.
   DB.Execute ("CREATE TABLE ""a?"" (""q""""x"" VARCHAR(50))");
   DB.Execute ("INSERT INTO ""a?"" VALUES ('it''s ?')");
   declare
      Stmt : Statement_Type'Class :=
        DB.Prepare ("SELECT ""q""""x"" FROM ""a?"" /* ? */ WHERE ""q""""x"" = ? -- ?" & ASCII.LF);
      SQL : constant String (10 .. 30) := "SELECT id FROM people";
   begin
      Stmt.Set (1, "it's ?");
      Stmt.Execute;
      Check (Stmt.Next and then Text_Type'(Stmt.Get (1)) = "it's ?", "Quoted name/literal");
      DB.Execute (SQL);
   end;

   Reject ("SELECT missing FROM people");
   Reject ("SELECT id FROM people WHERE id = 1; DELETE FROM people");
   Reject ("SELECT id FROM people /*");
   Reject ("SELECT 'unterminated FROM people");
   Reject ("CREATE TABLE duplicate (x INTEGER, X INTEGER)");
   Reject ("CREATE TABLE keys (x INTEGER PRIMARY KEY, y INTEGER PRIMARY KEY)");
   Reject ("SELECT id FROM people JOIN other ON id = id");
   Reject ("SELECT id FROM people WHERE id = ?");
   Reject ("SELECT id FROM people WHERE");
   Reject ("SELECT id FROM people WHERE id = 1e");
   Reject ("SELECT id FROM people WHERE id = 1000000000000000000000");
   Reject ("INSERT INTO people VALUES (6, 'x', 1, TRUE) trailing");
   Expect_Count ("", 4);

   -- A result is a detached snapshot while another statement writes.
   declare
      Query : Statement_Type'Class := DB.Prepare ("SELECT id FROM people ORDER BY id");
   begin
      Query.Execute;
      DB.Execute ("DELETE FROM people");
      for J in 1 .. 4 loop
         Check (Query.Next and then Integer_Type'(Query.Get (1)) = Integer_Type (J),
                "Result snapshot changed during write");
      end loop;
      Check (not Query.Next, "Snapshot extra row");
      Query.Reset;
      Query.Execute;
      Check (not Query.Next and then Query.Column_Count = 1, "Reset result snapshot");
   end;
   Expect_Count ("", 0);
   Reject ("SELECT id FROM people WHERE balance = 'bad'");
   Reject ("UPDATE people SET balance = 'bad'");

   declare
      Stmt : Statement_Type'Class := Other.Prepare ("SELECT COUNT(*) FROM people");
   begin
      Stmt.Execute;
      Check (Stmt.Next and then Integer_Type'(Stmt.Get (1)) = 0, "Connection isolation");
   end;
   declare
      Dead : Statement_Type'Class := Orphan;
   begin
      begin
         Dead.Execute;
         raise Program_Error with "Finalized connection still usable";
      exception
         when Statement_Error => null;
      end;
      Dead.Close;
   end;

   DB.Close;
   DB.Open;
   Reject ("SELECT * FROM people");
   DB.Close;
   Other.Close;
   Put_Line ("Memory SQL, NULL semantics, constraints, transactions, atomicity and lifetime tests passed");
end Test_Memory;
