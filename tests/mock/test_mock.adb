with Ada.Exceptions; use Ada.Exceptions;
with Ada.Calendar;
with Ada.Calendar.Formatting;
with Ada.Streams;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Ada.Text_IO; use Ada.Text_IO;
with NATDB.Connections; use NATDB.Connections;
with NATDB.Mock; use NATDB.Mock;
with NATDB.Selected;

procedure Test_Mock is
   use type Ada.Calendar.Time;
   use type Ada.Streams.Stream_Element_Array;

   DB : NATDB.Mock.Database_Type;
   Selected_DB : NATDB.Selected.Database_Type renames DB;
   Expected_Error : exception;

   Create_SQL : constant String :=
     "CREATE TABLE items (i BIGINT, r DOUBLE PRECISION, d DECIMAL(18,8), b BOOLEAN, "
     & "t VARCHAR(100), ts VARCHAR(40), bin BLOB, n VARCHAR(100), "
     & "empty_text VARCHAR(100), empty_blob BLOB)";
   Insert_SQL : constant String := "INSERT INTO items VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)";
   Query_SQL  : constant String := "SELECT * FROM items WHERE i >= ? ORDER BY i";
   Stamp : constant Time_Type :=
     Ada.Calendar.Formatting.Time_Of (2026, 12, 28, 12, 34, 56, 0.123456789, Time_Zone => 0);
   Amount : constant Decimal_Type := 1234567890.12345678;
   Text : constant Text_Type := "O'Connor Gr" & Character'Val (195) & Character'Val (188)
     & Character'Val (195) & Character'Val (159) & "e" & ASCII.NUL & "!";
   Blob : constant Binary_Type (10 .. 12) := (0, 42, 255);
   Empty_Blob : constant Binary_Type (1 .. 0) := (others => 0);
   Parameters : constant Value_List :=
     (To_Value (Integer_Type'First), To_Value (Float_Type'(1.25)),
      To_Value (Amount), To_Value (Boolean_Type'(True)), To_Value (Text), To_Value (Stamp),
      To_Value (Blob), Null_Value, To_Value (""), To_Value (Empty_Blob));
   Names : constant Name_List :=
     (To_Unbounded_String ("i"), To_Unbounded_String ("r"),
      To_Unbounded_String ("d"), To_Unbounded_String ("b"),
      To_Unbounded_String ("t"), To_Unbounded_String ("ts"),
      To_Unbounded_String ("bin"), To_Unbounded_String ("n"),
      To_Unbounded_String ("empty_text"), To_Unbounded_String ("empty_blob"));

   procedure Check (OK : Boolean; Message : String) is
   begin
      if not OK then
         raise Program_Error with Message;
      end if;
   end Check;

   -- This application logic knows only the shared interface.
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

      Connection.Execute (Create_SQL);
      declare
         S : Statement_Type'Class := Connection.Prepare (Insert_SQL);
         Mutable_Text : String (Text'Range) := Text;
         Mutable_Blob : Binary_Type (Blob'Range) := Blob;
      begin
         S.Set (1, Integer_Type'First);
         S.Set (2, Float_Type'(1.25));
         S.Set (3, Amount);
         S.Set (4, Boolean_Type'(True));
         S.Set (5, Mutable_Text);
         S.Set (6, Stamp);
         S.Set (7, Mutable_Blob);
         S.Set_Null (8);
         S.Set (9, "");
         Mutable_Text := (others => '#');
         Mutable_Blob := (others => 0);
         begin
            S.Execute;
            raise Program_Error with "missing binding accepted";
         exception
            when Statement_Error => null;
         end;
         S.Set (10, Empty_Blob);
         S.Set (1, Integer_Type'(7));
         begin
            S.Execute;
            raise Program_Error with "wrong binding accepted";
         exception
            when Statement_Error => null;
         end;
         S.Set (1, Integer_Type'First);
         S.Execute;
         Check (S.Affected_Rows = 1, "affected rows");
         Check (not S.Next, "write result");
         S.Reset;
         S.Set (1, Integer_Type'First);
         begin
            S.Execute;
            raise Program_Error with "Reset retained other parameter slots";
         exception
            when Statement_Error => null;
         end;
      end;

      declare
         S : Statement_Type'Class := Connection.Prepare (Query_SQL);
      begin
         Check (S.Column_Count = 10 and then S.Column_Name (5) = "t", "metadata");
         begin
            Connection.Close;
            raise Program_Error with "live statement close accepted";
         exception
            when Connection_Error => null;
         end;
         Check (Connection.Is_Open, "failed close preserved connection");
         S.Set (1, Integer_Type'First);
         S.Execute;
         begin
            Check (Integer_Type'(S.Get (1)) = 0, "Get before Next");
            raise Program_Error with "Get before Next accepted";
         exception
            when Statement_Error => null;
         end;
         Check (S.Next, "first row");
         Check (Integer_Type'(S.Get (1)) = Integer_Type'First, "integer");
         Check (Float_Type'(S.Get (2)) = 1.25, "real");
         Check (Decimal_Type'(S.Get (3)) = Amount, "decimal");
         Check (Boolean_Type'(S.Get (4)), "Boolean_Type true");
         Check (Text_Type'(S.Get (5)) = Text, "UTF-8/NUL and bound ownership");
         Check (Time_Type'(S.Get (6)) = Stamp, "time");
         Check (Binary_Type'(S.Get (7)) = Blob, "binary and bound ownership");
         Check (S.Is_Null (8), "NULL");
         Check (not S.Is_Null (9) and then Text_Type'(S.Get (9)) = "", "empty text");
         Check (not S.Is_Null (10) and then Binary_Type'(S.Get (10)) = Empty_Blob, "empty blob");
         begin
            Check (Text_Type'(S.Get (8)) = "", "NULL text accepted");
            raise Program_Error with "NULL text accepted";
         exception
            when Statement_Error => null;
         end;
         begin
            Check (Integer_Type'(S.Get (5)) = 0, "wrong getter accepted");
            raise Program_Error with "wrong getter accepted";
         exception
            when Statement_Error => null;
         end;
         Check (S.Next and then Integer_Type'(S.Get (1)) = 42, "second row");
         Check (not S.Next and then not S.Next, "result end");
         S.Reset;
         begin
            S.Execute;
            raise Program_Error with "Reset retained bindings";
         exception
            when Statement_Error => null;
         end;
         S.Set (1, Integer_Type'First);
         S.Execute;
         Check (S.Next, "reset/replay");
         S.Close;
         S.Close;
      end;

      declare
         S : Statement_Type'Class := Connection.Prepare ("SELECT ?");
      begin
         S.Set (1, Boolean_Type'(False));
         S.Execute;
         Check (S.Next and then not Boolean_Type'(S.Get (1)), "Boolean_Type false");
         Check (S.Next and then S.Is_Null (1), "Boolean_Type NULL");
         begin
            Check (not Boolean_Type'(S.Get (1)), "NULL Boolean_Type accepted");
            raise Program_Error with "NULL Boolean_Type accepted";
         exception
            when Statement_Error => null;
         end;
         Check (S.Next, "invalid Boolean_Type row");
         begin
            Check (not Boolean_Type'(S.Get (1)), "Invalid Boolean_Type accepted");
            raise Program_Error with "Invalid Boolean_Type accepted";
         exception
            when Statement_Error => null;
         end;
         Check (not S.Next, "Boolean_Type result end");
      end;

      Connection.Execute ("DROP TABLE items");
      Connection.Close;
      Connection.Close;
      Check (not Connection.Is_Open, "class-wide Close");
      Connection.Open;
      Connection.Close;
   end Exercise;

   procedure Test_SQL_Validation is
      F : Mock_Type;
      procedure Reject_SQL (SQL, Message : String) is
      begin
         begin
            F.Expect (SQL);
            raise Program_Error with "Expect accepted invalid SQL";
         exception
            when E : Statement_Error =>
               Check (Exception_Message (E) = Message, "Expect SQL validation");
         end;
         begin
            F.Execute (SQL);
            raise Program_Error with "Execute accepted invalid SQL";
         exception
            when E : Statement_Error =>
               Check (Exception_Message (E) = Message, "Execute SQL validation");
         end;
         begin
            declare
               S : Statement_Type'Class := F.Prepare (SQL);
            begin
               S.Close;
               raise Program_Error with "Prepare accepted invalid SQL";
            end;
         exception
            when E : Statement_Error =>
               Check (Exception_Message (E) = Message, "Prepare SQL validation");
         end;
      end Reject_SQL;
   begin
      F.Expect ("SELECT 1");
      F.Open;
      Reject_SQL ("", "Empty SQL statement");
      Reject_SQL ("SELECT 1" & ASCII.NUL & "invalid", "NUL in SQL statement");
      F.Execute ("SELECT 1");
      F.Close;
      F.Verify;
   end Test_SQL_Validation;

   procedure Test_Faults is
      F : Mock_Type;
   begin
      F.Expect ("SELECT 1", Columns => (1 => To_Unbounded_String ("value")));
      F.Add_Row ((1 => To_Value (Integer_Type'(1))));
      F.Fail_Next (Open_Call);
      begin
         F.Open;
         raise Program_Error with "Open fault not raised";
      exception
         when Connection_Error => null;
      end;
      Check (not F.Is_Open, "failed Open");
      F.Open;
      F.Fail_Next (Prepare_Call);
      begin
         declare
            S : Statement_Type'Class := F.Prepare ("SELECT 1");
         begin
            S.Close;
            raise Program_Error with "Prepare fault not raised";
         end;
      exception
         when Database_Error => null;
      end;
      begin
         declare
            S : Statement_Type'Class := F.Prepare ("SELECT unexpected");
         begin
            S.Close;
            raise Program_Error with "unexpected SQL accepted";
         end;
      exception
         when Statement_Error => null;
      end;

      begin
         declare
            S : Statement_Type'Class := F.Prepare ("SELECT 1");
         begin
            F.Fail_Next (Execute_Call);
            begin
               S.Execute;
               raise Program_Error with "Execute fault not raised";
            exception
               when Database_Error => null;
            end;
            S.Reset;
            S.Execute;
            F.Fail_Next (Next_Call);
            begin
               Check (S.Next, "Next fault");
               raise Program_Error with "Next fault not raised";
            exception
               when Database_Error => null;
            end;
            S.Reset;
            S.Execute;
            Check (S.Next and then Integer_Type'(S.Get (1)) = 1, "retry after fault");
            raise Expected_Error;
         end;
      exception
         when Expected_Error => null;
      end;

      F.Fail_Next (Begin_Call);
      begin
         F.Begin_Transaction;
         raise Program_Error with "Begin fault not raised";
      exception
         when Database_Error => null;
      end;
      F.Begin_Transaction;
      begin
         F.Begin_Transaction;
         raise Program_Error with "nested transaction accepted";
      exception
         when Connection_Error => null;
      end;
      F.Fail_Next (Commit_Call);
      begin
         F.Commit;
         raise Program_Error with "Commit fault not raised";
      exception
         when Database_Error => null;
      end;
      F.Fail_Next (Rollback_Call);
      begin
         F.Rollback;
         raise Program_Error with "Rollback fault not raised";
      exception
         when Database_Error => null;
      end;
      F.Rollback;
      F.Rollback;
      F.Begin_Transaction;
      F.Commit;
      F.Close;
      F.Verify;
   end Test_Faults;

   -- A prepared but never executed expectation must not pass Verify.
   procedure Test_Unfulfilled is
      F : Mock_Type;
   begin
      F.Expect ("SELECT 1");
      F.Open;
      declare
         S : Statement_Type'Class := F.Prepare ("SELECT 1");
      begin
         S.Close;
      end;
      F.Close;
      begin
         F.Verify;
         raise Program_Error with "unused execution accepted";
      exception
         when Statement_Error => null;
      end;
   end Test_Unfulfilled;

   -- The application must keep its connection alive. This deliberately
   -- defensive case checks that a statement cannot use a finalized owner.
   function Orphan return Statement_Type'Class is
      F : Mock_Type;
   begin
      F.Expect ("SELECT 1");
      F.Open;
      return F.Prepare ("SELECT 1");
   end Orphan;

   Second_Row : Value_List := Parameters;
begin
   Second_Row (1) := To_Value (Integer_Type'(42));
   DB.Expect (Create_SQL);
   DB.Expect (Insert_SQL, Parameters => Parameters, Affected_Rows => 1);
   DB.Expect (Query_SQL, Parameters => (1 => To_Value (Integer_Type'First)),
              Columns => Names);
   DB.Add_Row (Parameters);
   DB.Add_Row (Second_Row);
   DB.Expect ("SELECT ?", Parameters => (1 => To_Value (Boolean_Type'(False))),
              Columns => (1 => To_Unbounded_String ("b")));
   DB.Add_Row ((1 => To_Value (Boolean_Type'(False))));
   DB.Add_Row ((1 => Null_Value));
   DB.Add_Row ((1 => To_Value (Integer_Type'(2))));
   DB.Expect ("DROP TABLE items");
   Exercise (Selected_DB);
   DB.Verify;
   Test_SQL_Validation;
   Test_Faults;
   Test_Unfulfilled;
   declare
      S : Statement_Type'Class := Orphan;
   begin
      begin
         S.Execute;
         raise Program_Error with "orphan statement accepted";
      exception
         when Statement_Error => null;
      end;
      S.Close;
   end;
   Put_Line ("Mock type, expectation, fault and lifetime tests passed");
end Test_Mock;
