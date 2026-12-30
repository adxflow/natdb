with Ada.Text_IO; use Ada.Text_IO;
with NATDB.Connections; use NATDB.Connections;
with NATDB.Selected;

procedure Transactions is
   DB : NATDB.Selected.Database_Type;
begin
   DB.Open;
   DB.Execute ("CREATE TABLE natdb_ledger (entry_text VARCHAR(100))");

   DB.Begin_Transaction;
   begin
      DB.Execute ("INSERT INTO natdb_ledger (entry_text) VALUES ('committed')");
      DB.Commit;
   exception
      when others =>
         DB.Rollback;
         raise;
   end;

   DB.Begin_Transaction;
   begin
      DB.Execute ("INSERT INTO natdb_ledger (entry_text) VALUES ('rolled back')");
      DB.Rollback;
   exception
      when others =>
         DB.Rollback;
         raise;
   end;

   declare
      Stmt : Statement_Type'Class :=
        DB.Prepare ("SELECT entry_text FROM natdb_ledger");
   begin
      Stmt.Execute;
      while Stmt.Next loop
         Put_Line (Text_Type'(Stmt.Get (1)));
      end loop;
   end;

   DB.Execute ("DROP TABLE natdb_ledger");
   DB.Close;
end Transactions;
