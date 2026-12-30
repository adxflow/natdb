with Ada.Text_IO; use Ada.Text_IO;
with NATDB.Connections; use NATDB.Connections;
with NATDB.Selected;

procedure Hello is
   DB : NATDB.Selected.Database_Type;
begin
   DB.Open;
   DB.Execute ("CREATE TABLE natdb_hello (message VARCHAR(100))");
   DB.Execute ("INSERT INTO natdb_hello (message) VALUES ('Hello NATDB!')");

   declare
      Stmt : Statement_Type'Class :=
        DB.Prepare ("SELECT message FROM natdb_hello");
   begin
      Stmt.Execute;
      while Stmt.Next loop
         Put_Line (Text_Type'(Stmt.Get (1)));
      end loop;
   end;

   DB.Execute ("DROP TABLE natdb_hello");
   DB.Close;
end Hello;
