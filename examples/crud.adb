with Ada.Text_IO; use Ada.Text_IO;
with NATDB.Connections; use NATDB.Connections;
with NATDB.Selected;

procedure CRUD is
   DB : NATDB.Selected.Database_Type;
   Id : Integer_Type;
begin
   DB.Open;
   DB.Execute ("CREATE TABLE natdb_contacts "
               & "(id INTEGER PRIMARY KEY, name VARCHAR(100) NOT NULL)");

   declare
      Stmt : Statement_Type'Class :=
        DB.Prepare ("INSERT INTO natdb_contacts (id, name) VALUES (?, ?)");
   begin
      Stmt.Set (1, Integer_Type'(1));
      Stmt.Set (2, "Ada Lovelace");
      Stmt.Execute;
   end;

   declare
      Stmt : Statement_Type'Class :=
        DB.Prepare ("UPDATE natdb_contacts SET name = ? WHERE id = ?");
   begin
      Stmt.Set (1, "Ada");
      Stmt.Set (2, Integer_Type'(1));
      Stmt.Execute;
      Put_Line ("Updated:" & Natural'Image (Stmt.Affected_Rows));
   end;

   declare
      Stmt : Statement_Type'Class :=
        DB.Prepare ("SELECT id, name FROM natdb_contacts ORDER BY id");
   begin
      Stmt.Execute;
      while Stmt.Next loop
         Id := Stmt.Get (1);
         Put_Line (Integer_Type'Image (Id) & " " & Text_Type'(Stmt.Get (2)));
      end loop;
   end;

   declare
      Stmt : Statement_Type'Class :=
        DB.Prepare ("DELETE FROM natdb_contacts WHERE id = ?");
   begin
      Stmt.Set (1, Integer_Type'(1));
      Stmt.Execute;
   end;

   DB.Execute ("DROP TABLE natdb_contacts");
   DB.Close;
end CRUD;
