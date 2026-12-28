with Ada.Text_IO; use Ada.Text_IO;
with NATDB.Backend; use NATDB.Backend;
with NATDB.Backend.SQLite;

procedure Hello is
   DB : SQLite.SQLite_Type;
   Stmt : Statement_Access;
   Message : Text_Type (1 .. 12);
begin
   DB.Open;
   Stmt := DB.Prepare ("SELECT 'Hello NATDB!'");
   Stmt.Execute;
   if Stmt.Next then
      Message := Stmt.Get (1);
      Put_Line (Message);
   end if;
   Release (Stmt);
   DB.Close;
exception
   when others =>
      Release (Stmt);
      raise;
end Hello;
