with Ada.Text_IO; use Ada.Text_IO;
with NATDB.Backend; use NATDB.Backend;
with NATDB.Backend.SQLite;

procedure Hello is
   DB : SQLite.SQLite_Type;
begin
   DB.Open;
   declare
      Stmt : Statement_Type'Class := DB.Prepare ("SELECT 'Hello NATDB!'");
   begin
      Stmt.Execute;
      if Stmt.Next then
         Put_Line (Text_Type'(Stmt.Get (1)));
      end if;
   end;
   DB.Close;
end Hello;
