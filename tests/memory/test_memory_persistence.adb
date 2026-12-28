with Ada.Calendar;
with Ada.Calendar.Formatting;
with Ada.Command_Line;
with Ada.Directories;
with Ada.Streams;
with Ada.Streams.Stream_IO;
with Ada.Text_IO; use Ada.Text_IO;
with NATDB.Backend; use NATDB.Backend;
with NATDB.Backend.Selected;

procedure Test_Memory_Persistence is
   package FS renames Ada.Directories;
   package IO renames Ada.Streams.Stream_IO;
   use type Ada.Calendar.Time;
   use type Ada.Streams.Stream_Element_Array;
   use type FS.File_Size;

   -- The runner passes a newly created temporary directory. Never use an
   -- application database for this executable.
   Dir : constant String := Ada.Command_Line.Argument (1);
   Filename : constant String := FS.Compose (Dir, "data.natdb");
   Temp : constant String := Filename & ".tmp";
   Backup : constant String := Filename & ".bak";
   Corrupt : constant String := FS.Compose (Dir, "corrupt.natdb");
   Truncated : constant String := FS.Compose (Dir, "truncated.natdb");
   DB, Other : Selected.Database_Type;

   Int : constant Integer_Type := Integer_Type'First + 7;
   Real : constant Float_Type := Float_Type'Adjacent (1.0, 2.0);
   Fixed : constant Decimal_Type := Decimal_Type'(-9876543210.12345678);
   Stamp : constant Time_Type :=
     Ada.Calendar.Formatting.Time_Of (2026, 12, 28, 12, 34, 56, 0.123456789, Time_Zone => 0);
   Text : constant Text_Type := "Ada " & Character'Val (195) & Character'Val (188)
     & ASCII.NUL & "tail";
   Blob : constant Binary_Type (10 .. 13) := (0, 255, 1, 128);
   Empty_Blob : constant Binary_Type (1 .. 0) := (others => 0);

   procedure Check (OK : Boolean; Message : String) is
   begin
      if not OK then
         raise Program_Error with Message;
      end if;
   end Check;

   function Count return Integer_Type is
      Stmt : Statement_Type'Class := DB.Prepare ("SELECT COUNT(*) FROM records");
   begin
      Stmt.Execute;
      Check (Stmt.Next, "COUNT result missing");
      return Stmt.Get (1);
   end Count;

   procedure Check_Values is
      Query : Statement_Type'Class :=
        DB.Prepare ("SELECT i, f, d, b, t, ts, bytes, optional FROM records WHERE id = ?");
   begin
      Query.Set (1, Integer_Type'(1));
      Query.Execute;
      Check (Query.Next, "Persisted typed row missing");
      Check (Integer_Type'(Query.Get (1)) = Int, "Integer persistence");
      Check (Float_Type'(Query.Get (2)) = Real, "Exact float persistence");
      Check (Decimal_Type'(Query.Get (3)) = Fixed, "Exact decimal persistence");
      Check (Boolean_Type'(Query.Get (4)), "Boolean persistence");
      Check (Text_Type'(Query.Get (5)) = Text, "UTF-8/NUL text persistence");
      Check (Time_Type'(Query.Get (6)) = Stamp, "Exact timestamp persistence");
      Check (Binary_Type'(Query.Get (7)) = Blob, "Binary persistence");
      Check (Query.Is_Null (8), "NULL persistence");
      Check (not Query.Next, "Extra typed row");
      Query.Reset;
      Query.Set (1, Integer_Type'(2));
      Query.Execute;
      Check (Query.Next, "Persisted empty row missing");
      Check (not Query.Is_Null (5) and then Text_Type'(Query.Get (5)) = "",
             "Empty text vs NULL persistence");
      Check (not Query.Is_Null (7) and then Binary_Type'(Query.Get (7)) = Empty_Blob,
             "Empty binary vs NULL persistence");
      Check (not Query.Is_Null (4) and then not Boolean_Type'(Query.Get (4)),
             "False vs NULL persistence");
      Check (Query.Is_Null (1) and Query.Is_Null (2) and Query.Is_Null (3)
             and Query.Is_Null (6) and Query.Is_Null (8), "NULL typed fields");
   end Check_Values;

   procedure Reject_Table (Name : String) is
   begin
      DB.Execute ("SELECT * FROM " & Name);
      raise Program_Error with "Unexpected table: " & Name;
   exception
      when Statement_Error => null;
   end Reject_Table;

   procedure Reject_File (Name : String) is
      Before : constant FS.File_Size := FS.Size (Name);
   begin
      begin
         DB.Open (Name);
         raise Program_Error with "Invalid database was accepted";
      exception
         when Connection_Error => null;
      end;
      Check (not DB.Is_Open and then FS.Size (Name) = Before,
             "Invalid database was opened or overwritten");
   end Reject_File;

   procedure Write_Rows is
      Insert_Stmt : Statement_Type'Class :=
        DB.Prepare ("INSERT INTO records VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)");
   begin
      Insert_Stmt.Set (1, Integer_Type'(1));
      Insert_Stmt.Set (2, Int);
      Insert_Stmt.Set (3, Real);
      Insert_Stmt.Set (4, Fixed);
      Insert_Stmt.Set (5, True);
      Insert_Stmt.Set (6, Text);
      Insert_Stmt.Set (7, Stamp);
      Insert_Stmt.Set (8, Blob);
      Insert_Stmt.Set_Null (9);
      Insert_Stmt.Execute;
      Insert_Stmt.Reset;
      Insert_Stmt.Set (1, Integer_Type'(2));
      Insert_Stmt.Set_Null (2);
      Insert_Stmt.Set_Null (3);
      Insert_Stmt.Set_Null (4);
      Insert_Stmt.Set (5, False);
      Insert_Stmt.Set (6, "");
      Insert_Stmt.Set_Null (7);
      Insert_Stmt.Set (8, Empty_Blob);
      Insert_Stmt.Set_Null (9);
      Insert_Stmt.Execute;
   end Write_Rows;

begin
   if Ada.Command_Line.Argument_Count = 2 and then Ada.Command_Line.Argument (2) = "read" then
      DB.Open (Filename);
      Check_Values;
      Check (Count = 6, "Cross-process snapshot count");
      DB.Close;
      Put_Line ("Memory cross-process reopen passed");
      return;
   end if;

   Check (not FS.Exists (Filename) and not FS.Exists (Backup) and not FS.Exists (Temp),
          "Persistence test requires an empty temporary directory");
   DB.Open (Filename);
   Check (DB.Is_Open, "File-mode Open");
   begin
      Other.Open (Filename);
      raise Program_Error with "Duplicate file-mode open accepted";
   exception
      when Connection_Error => null;
   end;
   Check (not Other.Is_Open, "Duplicate file-mode Open leaked connection");
   Other.Open; -- Pure in-memory connections remain independent.
   Other.Close;

   DB.Execute ("CREATE TABLE records (id INTEGER PRIMARY KEY, i INTEGER, "
               & "f DOUBLE PRECISION, d DECIMAL(18,8), b BOOLEAN, t VARCHAR(2048), "
               & "ts TIMESTAMP, bytes BLOB, optional VARCHAR(10))");
   Write_Rows;
   Check (not FS.Exists (Filename), "Execute wrote a snapshot prematurely");
   DB.Close;
   Check (FS.Exists (Filename) and not FS.Exists (Backup), "Initial explicit Close did not save");

   DB.Open (Filename);
   Check_Values;
   Check (Count = 2, "Reopen count");
   begin
      DB.Execute ("INSERT INTO records (id) VALUES (1)");
      raise Program_Error with "Persisted primary key lost";
   exception
      when Statement_Error => null;
   end;
   DB.Close;
   Check (not FS.Exists (Backup), "Clean Close rewrote snapshot");

   -- Rollback and Close with an open transaction must not publish the
   -- transaction, but must preserve prior standalone dirty writes.
   DB.Open (Filename);
   DB.Execute ("INSERT INTO records (id) VALUES (3)");
   DB.Begin_Transaction;
   DB.Execute ("CREATE TABLE rolled_back (x INTEGER)");
   DB.Execute ("DELETE FROM records");
   DB.Rollback;
   Check (Count = 3, "Rollback lost standalone changes");
   Reject_Table ("rolled_back");
   DB.Begin_Transaction;
   DB.Execute ("DROP TABLE records");
   DB.Execute ("CREATE TABLE discarded (x INTEGER)");
   DB.Close;
   DB.Open (Filename);
   Check (Count = 3, "Close persisted uncommitted changes");
   Reject_Table ("discarded");
   Check_Values;
   DB.Close;

   -- Commit must persist even without a later explicit Close.
   declare
      Local : Selected.Database_Type;
   begin
      Local.Open (Filename);
      Local.Begin_Transaction;
      Local.Execute ("INSERT INTO records (id) VALUES (4)");
      Local.Commit;
      Local.Execute ("INSERT INTO records (id) VALUES (99)");
      -- Finalization releases the file reservation without attempting a
      -- potentially failing save. The unflushed id 99 must not survive.
   end;
   DB.Open (Filename);
   Check (Count = 4, "Commit did not save or implicit finalization saved dirty data");

   -- A directory occupying the reserved temporary path forces a real save
   -- failure without depending on OS permissions or the running user.
   FS.Create_Directory (Temp);
   DB.Begin_Transaction;
   DB.Execute ("INSERT INTO records (id) VALUES (5)");
   begin
      DB.Commit;
      raise Program_Error with "Commit accepted a blocked temporary path";
   exception
      when Database_Error => null;
   end;
   Check (DB.Is_Open and then Count = 5, "Failed commit lost live state");
   begin
      DB.Begin_Transaction;
      raise Program_Error with "Failed commit ended the transaction";
   exception
      when Database_Error => null;
   end;
   FS.Delete_Directory (Temp);
   DB.Rollback;
   Check (Count = 4, "Rollback after failed commit");
   DB.Close;
   DB.Open (Filename);
   Check (Count = 4, "Failed commit overwrote previous snapshot");

   DB.Begin_Transaction;
   DB.Execute ("INSERT INTO records (id) VALUES (5)");
   FS.Create_Directory (Temp);
   begin
      DB.Commit;
      raise Program_Error with "Commit accepted blocked temporary path";
   exception
      when Database_Error => null;
   end;
   FS.Delete_Directory (Temp);
   DB.Commit; -- Retry the same pending transaction.

   DB.Execute ("INSERT INTO records (id) VALUES (6)");
   FS.Create_Directory (Temp);
   begin
      DB.Close;
      raise Program_Error with "Close accepted a blocked temporary path";
   exception
      when Database_Error => null;
   end;
   Check (DB.Is_Open and then Count = 6, "Failed Close lost dirty data");
   FS.Delete_Directory (Temp);
   DB.Close;
   DB.Close; -- idempotent
   DB.Open (Filename);
   Check (Count = 6, "Failed Close retry did not persist");

   -- Live statements block Close before any file I/O.
   declare
      S : Statement_Type'Class := DB.Prepare ("SELECT id FROM records");
   begin
      begin
         DB.Close;
         raise Program_Error with "File-mode Close accepted a live statement";
      exception
         when Connection_Error => null;
      end;
      S.Close;
   end;
   DB.Close;

   -- Simulate interrupted publication between the two standard renames.
   FS.Delete_File (Backup);
   FS.Rename (Filename, Backup);
   declare
      F : File_Type;
   begin
      Create (F, Out_File, Temp);
      Put (F, "partial snapshot");
      Close (F);
   end;
   DB.Open (Filename);
   Check (Count = 6 and FS.Exists (Filename), "Backup recovery");
   DB.Execute ("UPDATE records SET optional = NULL WHERE id = 6");
   DB.Close;
   Check (not FS.Exists (Temp), "Stale temporary file not removed after save");

   -- Invalid and truncated input must be rejected, never reset to empty.
   declare
      F : File_Type;
      Stream_File : IO.File_Type;
   begin
      Create (F, Out_File, Corrupt);
      Put (F, "not a NATDB database");
      Close (F);
      IO.Create (Stream_File, IO.Out_File, Truncated);
      String'Write (IO.Stream (Stream_File), "NATDB-MEM-001");
      IO.Close (Stream_File);
   end;
   Reject_File (Corrupt);
   Reject_File (Truncated);

   Put_Line ("Memory persistence types, save boundaries, rollback, recovery and failures passed");
end Test_Memory_Persistence;
