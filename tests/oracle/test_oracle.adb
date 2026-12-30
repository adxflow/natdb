with Ada.Calendar;
with Ada.Calendar.Formatting;
with Ada.Text_IO; use Ada.Text_IO;
with NATDB.Connections; use NATDB.Connections;
with NATDB.Oracle;

procedure Test_Oracle is
   use type Ada.Calendar.Time;
   DB : NATDB.Oracle.Database_Type;
   Expected_Error : exception;
   Stamp : constant Time_Type :=
     Ada.Calendar.Formatting.Time_Of
       (2026, 12, 28, 12, 34, 56, 0.123456789, Time_Zone => 0);
   NUL_Text : constant Text_Type := "a" & ASCII.NUL & "b";
   Long_Text : constant Text_Type :=
     (1 .. 100_000 => 'x') & Character'Val (195) & Character'Val (188)
     & Character'Val (240) & Character'Val (159) & Character'Val (152)
     & Character'Val (128) & ASCII.NUL;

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
         S.Execute;
         raise Program_Error with "Invalid or multiple SQL commands accepted";
      end;
   exception
      when Database_Error | Statement_Error => null;
   end Reject_SQL;

   function Row_Count return Integer_Type is
      S : Statement_Type'Class := DB.Prepare ("SELECT COUNT(*) FROM natdb_oracle_test");
   begin
      S.Execute;
      Check (S.Next, "Count row");
      return S.Get (1);
   end Row_Count;

begin
   DB.Open;
   DB.Execute ("CREATE TABLE natdb_oracle_test (id NUMBER(19,0) PRIMARY KEY,"
               & " payload CLOB, stamp TIMESTAMP(9), short_text VARCHAR2(100))");
   declare
      S : Statement_Type'Class :=
        DB.Prepare ("INSERT INTO natdb_oracle_test VALUES (?, ?, ?, ?)");
   begin
      S.Set (1, Integer_Type'(1));
      S.Set (2, NUL_Text);
      S.Set (3, Stamp);
      S.Set (4, "  padded  ");
      S.Execute;
      Check (S.Affected_Rows = 1, "insert count");
      S.Reset;
      S.Set (1, Integer_Type'(2));
      S.Set (2, Long_Text);
      S.Set (3, Stamp);
      S.Set (4, "long CLOB");
      S.Execute;
      S.Reset;
      S.Set (1, Integer_Type'(3));
      S.Set (2, "");
      S.Set (3, Stamp);
      S.Set_Null (4);
      S.Execute;
      S.Reset;
      S.Set (1, Integer_Type'(4));
      S.Set_Null (2);
      S.Set_Null (3);
      S.Set_Null (4);
      S.Execute;
   end;

   declare
      A : Statement_Type'Class :=
        DB.Prepare ("SELECT id, payload, stamp, short_text FROM natdb_oracle_test ORDER BY id");
      B : Statement_Type'Class :=
        DB.Prepare ("SELECT id FROM natdb_oracle_test WHERE id = ?");
      Update_Stmt : Statement_Type'Class :=
        DB.Prepare ("UPDATE natdb_oracle_test SET id = id WHERE id = ?");
   begin
      begin
         DB.Close;
         raise Program_Error with "Close accepted live statements";
      exception
         when Connection_Error => null;
      end;
      Check (DB.Is_Open, "Failed close lost connection");

      A.Execute;
      Check (A.Column_Count = 4 and then A.Column_Name (2) = "PAYLOAD", "metadata");
      Check (A.Next, "First row");
      Check (Integer_Type'(A.Get (1)) = 1, "Integer row");
      Check (Text_Type'(A.Get (2)) = NUL_Text, "Embedded NUL lost");
      Check (Time_Type'(A.Get (3)) = Stamp, "Native TIMESTAMP(9)");
      Check (Text_Type'(A.Get (4)) = "  padded  ", "VARCHAR2 preserved spaces");
      B.Set (1, Integer_Type'(2));
      B.Execute;
      Check (B.Next and then Integer_Type'(B.Get (1)) = 2, "Independent result B");
      Check (not B.Next, "End B");
      Check (A.Next and then Integer_Type'(A.Get (1)) = 2, "Independent result A");
      Check (Text_Type'(A.Get (2)) = Long_Text, "Long CLOB bytes");
      Check (A.Next and then not A.Is_Null (2), "Empty CLOB became NULL");
      Check (Text_Type'(A.Get (2)) = "", "Empty CLOB bytes");
      Check (A.Next and then A.Is_Null (2) and then A.Is_Null (3), "NULL CLOB/time");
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

      Update_Stmt.Set (1, Integer_Type'(1));
      Update_Stmt.Execute;
      Check (Update_Stmt.Affected_Rows = 1, "Matched unchanged UPDATE");
   end;

   DB.Begin_Transaction;
   begin
      DB.Begin_Transaction;
      raise Program_Error with "Nested transaction accepted";
   exception
      when Connection_Error => null;
   end;
   DB.Execute ("INSERT INTO natdb_oracle_test (id) VALUES (5)");
   begin
      DB.Execute ("CREATE TABLE natdb_oracle_forbidden (id INTEGER)");
      raise Program_Error with "DDL accepted inside explicit transaction";
   exception
      when Database_Error | Statement_Error => null;
   end;
   DB.Rollback;
   DB.Rollback;
   Check (Row_Count = 4, "Rollback");

   DB.Begin_Transaction;
   DB.Execute ("INSERT INTO natdb_oracle_test (id) VALUES (6)");
   DB.Close;
   DB.Open;
   Check (Row_Count = 4, "Connection close rolled back");

   Reject_SQL ("SELECT FROM");
   Reject_SQL ("SELECT 1 FROM dual; SELECT 2 FROM dual");
   declare
      S : Statement_Type'Class :=
        DB.Prepare ("SELECT q'[literal ? ; :name]', ? FROM dual /* ? */");
   begin
      S.Set (1, Integer_Type'(42));
      S.Execute;
      Check (S.Next, "Oracle q-quote row");
      Check (Text_Type'(S.Get (1)) = "literal ? ; :name", "q-quote changed");
      Check (Integer_Type'(S.Get (2)) = 42, "q-quote marker count");
   end;

   declare
      S : Statement_Type'Class :=
        DB.Prepare ("SELECT CAST(9223372036854775808 AS NUMBER(19,0)), "
                    & "CAST(1.000000001 AS NUMBER(19,9)), 2 FROM dual");
   begin
      S.Execute;
      Check (S.Next, "Invalid type row");
      begin
         Check (Integer_Type'(S.Get (1)) = 0, "Integer overflow accepted");
         raise Program_Error with "Integer overflow accepted";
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

   begin
      declare
         S : Statement_Type'Class := DB.Prepare ("SELECT payload FROM natdb_oracle_test");
      begin
         S.Execute;
         Check (S.Next, "Unwinding row");
         raise Expected_Error;
      end;
   exception
      when Expected_Error => null;
   end;
   DB.Execute ("DROP TABLE natdb_oracle_test");
   DB.Close;
   DB.Close;
   Put_Line ("Oracle native types, transactions and lifetime tests passed");
end Test_Oracle;
