with Ada.Unchecked_Deallocation;

package body NATDB.Backend is

   procedure Free is new Ada.Unchecked_Deallocation
     (Statement_Type'Class, Statement_Access);

   procedure Release (Stmt : in out Statement_Access) is
   begin
      if Stmt /= null then
         Stmt.Close;
         Free (Stmt);
      end if;
   end Release;

end NATDB.Backend;
