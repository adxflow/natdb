with NATDB.Backend;

package body NATDB.Core is
   procedure Check_SQL (SQL : String) is
   begin
      if SQL'Length = 0 then
         raise Backend.Statement_Error with "Empty SQL statement";
      end if;
      for Ch of SQL loop
         if Ch = Character'Val (0) then
            raise Backend.Statement_Error with "NUL in SQL statement";
         end if;
      end loop;
   end Check_SQL;
end NATDB.Core;
