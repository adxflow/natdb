with Ada.Text_IO; use Ada.Text_IO;
with NATDB.Backend; use NATDB.Backend;
with NATDB.Backend.SQLite;

procedure Transactions is
   DB : SQLite.SQLite_Type;
   Stmt : Statement_Access;
begin
   DB.Open;
   DB.Execute ("CREATE TABLE ledger (entry TEXT)");

   DB.Begin_Transaction;
   begin
      DB.Execute ("INSERT INTO ledger VALUES ('committed')");
      DB.Commit;
   exception
      when others =>
         DB.Rollback;
         raise;
   end;

   DB.Begin_Transaction;
   DB.Execute ("INSERT INTO ledger VALUES ('rolled back')");
   DB.Rollback;

   Stmt := DB.Prepare ("SELECT entry FROM ledger");
   Stmt.Execute;
   while Stmt.Next loop
      Put_Line (Text_Type'(Stmt.Get (1)));
   end loop;
   Release (Stmt);
   DB.Close;
exception
   when others =>
      Release (Stmt);
      raise;
end Transactions;
