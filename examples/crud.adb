with Ada.Text_IO; use Ada.Text_IO;
with NATDB.Backend; use NATDB.Backend;
with NATDB.Backend.SQLite;

procedure CRUD is
   DB : SQLite.SQLite_Type;
   Stmt : Statement_Access;
   Id : Integer_Type;
begin
   DB.Open;
   DB.Execute ("CREATE TABLE contacts (id INTEGER PRIMARY KEY, name TEXT NOT NULL)");
   Stmt := DB.Prepare ("INSERT INTO contacts VALUES (?, ?)");
   Stmt.Set (1, Integer_Type'(1));
   Stmt.Set (2, "Ada Lovelace");
   Stmt.Execute;
   Release (Stmt);

   Stmt := DB.Prepare ("UPDATE contacts SET name = ? WHERE id = ?");
   Stmt.Set (1, "Ada");
   Stmt.Set (2, Integer_Type'(1));
   Stmt.Execute;
   Put_Line ("Updated:" & Natural'Image (Stmt.Affected_Rows));
   Release (Stmt);

   Stmt := DB.Prepare ("SELECT id, name FROM contacts ORDER BY id");
   Stmt.Execute;
   while Stmt.Next loop
      Id := Stmt.Get (1);
      Put_Line (Integer_Type'Image (Id) & " " & Text_Type'(Stmt.Get (2)));
   end loop;
   Release (Stmt);

   Stmt := DB.Prepare ("DELETE FROM contacts WHERE id = ?");
   Stmt.Set (1, Integer_Type'(1));
   Stmt.Execute;
   Release (Stmt);
   DB.Close;
exception
   when others =>
      Release (Stmt);
      raise;
end CRUD;
