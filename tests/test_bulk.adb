with Ada.Command_Line; use Ada.Command_Line;
with Ada.Exceptions;
with Ada.Real_Time; use Ada.Real_Time;
with Ada.Text_IO; use Ada.Text_IO;
with NATDB.Connections; use NATDB.Connections;
with NATDB.Selected;

procedure Test_Bulk is
   DB : NATDB.Selected.Database_Type;

   function Read_Row_Count return Positive is
   begin
      if Argument_Count = 0 then
         return 10_000;
      elsif Argument_Count = 1 then
         declare
            Count : constant Positive := Positive'Value (Argument (1));
         begin
            if Count >= 20 then
               return Count;
            end if;
         end;
      end if;
      raise Constraint_Error;
   exception
      when Constraint_Error =>
         raise Constraint_Error with "Usage: test_bulk [row_count >= 20]";
   end Read_Row_Count;

   Rows       : constant Positive := Read_Row_Count;
   Updated    : constant Positive := Rows / 2;
   Deleted    : constant Positive := Rows / 4;
   Remaining  : constant Positive := Rows - Deleted;
   Temporary  : constant Positive := Rows / 10;

   Table_Created : Boolean := False;
   In_Transaction : Boolean := False;
   Started : Time;

   procedure Check (OK : Boolean; Message : String) is
   begin
      -- Checks run even when compiler assertions are disabled.
      if not OK then
         raise Program_Error with Message;
      end if;
   end Check;

   procedure Report (Operation : String; Count : Natural; Start : Time) is
      Elapsed : constant Duration := To_Duration (Clock - Start);
   begin
      Put_Line (Operation & ":" & Natural'Image (Count)
                & " rows in" & Duration'Image (Elapsed) & " s");
   end Report;

   function Payload (Id : Positive) return Text_Type is
     ("row" & Positive'Image (Id));

   procedure Begin_Write is
   begin
      DB.Begin_Transaction;
      In_Transaction := True;
   end Begin_Write;

   procedure Commit_Write is
   begin
      DB.Commit;
      In_Transaction := False;
   end Commit_Write;

   procedure Insert_Rows is
      Stmt : Statement_Type'Class :=
        DB.Prepare ("INSERT INTO natdb_bulk (id, payload, score) VALUES (?, ?, ?)");
   begin
      for Id in 1 .. Rows loop
         Stmt.Set (1, Integer_Type (Id));
         Stmt.Set (2, Payload (Id));
         Stmt.Set (3, Integer_Type (Id) * 3);
         Stmt.Execute;
         Check (Stmt.Affected_Rows = 1, "INSERT affected rows");
         Stmt.Reset;
      end loop;
   end Insert_Rows;

   procedure Verify_Rows
     (Expected_Rows, Updated_Through, Temporary_Through : Natural) is
      Stmt : Statement_Type'Class :=
        DB.Prepare ("SELECT id, payload, score FROM natdb_bulk ORDER BY id");
      Count : Natural := 0;
   begin
      Stmt.Execute;
      Check (Stmt.Column_Count = 3, "SELECT column count");
      while Stmt.Next loop
         Check (Count < Expected_Rows, "Unexpected extra row");
         Count := Count + 1;
         declare
            Expected_Score : constant Integer_Type :=
              (if Count <= Temporary_Through then -2
               elsif Count <= Updated_Through then -1
               else Integer_Type (Count) * 3);
         begin
            Check (Integer_Type'(Stmt.Get (1)) = Integer_Type (Count),
                   "Missing, duplicate or out-of-order id");
            Check (Text_Type'(Stmt.Get (2)) = Payload (Count), "Payload mismatch");
            Check (Integer_Type'(Stmt.Get (3)) = Expected_Score, "Score mismatch");
         end;
      end loop;
      Check (Count = Expected_Rows, "SELECT row count");
      Check (not Stmt.Next, "SELECT end of result");
   end Verify_Rows;

   procedure Update_Rows (Through : Positive; Score : Integer_Type) is
      Stmt : Statement_Type'Class :=
        DB.Prepare ("UPDATE natdb_bulk SET score = ? WHERE id <= ?");
   begin
      Stmt.Set (1, Score);
      Stmt.Set (2, Integer_Type (Through));
      Stmt.Execute;
      Check (Stmt.Affected_Rows = Through, "UPDATE affected rows");
   end Update_Rows;

   procedure Delete_Rows is
      Stmt : Statement_Type'Class :=
        DB.Prepare ("DELETE FROM natdb_bulk WHERE id > ?");
   begin
      Stmt.Set (1, Integer_Type (Remaining));
      Stmt.Execute;
      Check (Stmt.Affected_Rows = Deleted, "DELETE affected rows");
   end Delete_Rows;

   procedure Verify_Count is
      Stmt : Statement_Type'Class := DB.Prepare ("SELECT COUNT(*) FROM natdb_bulk");
   begin
      Stmt.Execute;
      Check (Stmt.Next, "COUNT result missing");
      Check (Integer_Type'(Stmt.Get (1)) = Integer_Type (Remaining),
             "COUNT mismatch");
      Check (not Stmt.Next, "Unexpected extra COUNT result");
   end Verify_Count;

begin
   DB.Open;
   -- This table belongs to the test. Do not drop a pre-existing table.
   DB.Execute ("CREATE TABLE natdb_bulk (id INTEGER PRIMARY KEY, "
               & "payload VARCHAR(100) NOT NULL, score INTEGER NOT NULL)");
   Table_Created := True;
   Put_Line ("Bulk test:" & Positive'Image (Rows) & " rows");

   Started := Clock;
   Begin_Write;
   Insert_Rows;
   Commit_Write;
   Report ("INSERT + COMMIT", Rows, Started);

   Started := Clock;
   Verify_Rows (Rows, 0, 0);
   Report ("SELECT + VERIFY", Rows, Started);

   Started := Clock;
   Begin_Write;
   Update_Rows (Updated, -1);
   Commit_Write;
   Report ("UPDATE + COMMIT", Updated, Started);
   Verify_Rows (Rows, Updated, 0);

   Started := Clock;
   Begin_Write;
   Delete_Rows;
   Commit_Write;
   Report ("DELETE + COMMIT", Deleted, Started);

   Started := Clock;
   Verify_Count;
   Report ("COUNT", Remaining, Started);
   Verify_Rows (Remaining, Updated, 0);

   Started := Clock;
   Begin_Write;
   Update_Rows (Temporary, -2);
   Verify_Rows (Remaining, Updated, Temporary);
   DB.Rollback;
   In_Transaction := False;
   Report ("UPDATE + VERIFY + ROLLBACK", Temporary, Started);
   Verify_Count;
   Verify_Rows (Remaining, Updated, 0);

   DB.Execute ("DROP TABLE natdb_bulk");
   Table_Created := False;
   DB.Close;
   Put_Line ("Bulk data integrity and transaction tests passed");
exception
   when others =>
      -- Statements have left scope; clean up only our own table.
      begin
         if DB.Is_Open then
            if In_Transaction then
               DB.Rollback;
            end if;
            if Table_Created then
               DB.Execute ("DROP TABLE natdb_bulk");
            end if;
            DB.Close;
         end if;
      exception
         when E : others =>
            Put_Line (Standard_Error, "Bulk test cleanup failed: "
                      & Ada.Exceptions.Exception_Message (E));
      end;
      raise;
end Test_Bulk;
