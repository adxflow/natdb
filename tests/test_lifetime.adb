with Ada.Text_IO; use Ada.Text_IO;
with NATDB.Backend; use NATDB.Backend;
with NATDB.Backend.SQLite;

procedure Test_Lifetime is
   DB : SQLite.SQLite_Type;
   Expected_Error : exception;

   procedure Check (OK : Boolean; Message : String) is
   begin
      if not OK then raise Program_Error with Message; end if;
   end Check;

   -- Exercise dispatch through the abstract connection, not just SQLite.
   procedure Test_Dispatch (Connection : in out Connection_Type'Class) is
      A : Statement_Type'Class := Connection.Prepare ("SELECT ?");
      B : Statement_Type'Class := Connection.Prepare ("SELECT 2");
   begin
      begin
         A.Set (2, Integer_Type'(1));
         raise Program_Error with "invalid parameter accepted";
      exception
         when Statement_Error => null;
      end;
      begin
         Connection.Close;
         raise Program_Error with "closed with active statement";
      exception
         when Connection_Error => null;
      end;
      Check (Connection.Is_Open, "failed close must preserve connection");
      A.Set (1, Integer_Type'(42));
      A.Execute;
      B.Execute;
      Check (B.Next and then Integer_Type'(B.Get (1)) = 2, "independent statement B");
      Check (A.Next and then Integer_Type'(A.Get (1)) = 42, "independent statement A");

      -- Early Close is still optional and idempotent.
      A.Close;
      A.Close;
      -- B leaves scope with an active result row; it must finalize itself.
   end Test_Dispatch;
begin
   DB.Open;
   Test_Dispatch (DB);
   -- A busy close would prove that scope-based finalization leaked a handle.
   DB.Close;
   DB.Open;

   begin
      declare
         A : Statement_Type'Class := DB.Prepare ("SELECT 1; SELECT 2");
      begin
         A.Close;
         raise Program_Error with "multiple statements accepted";
      end;
   exception
      when Statement_Error => null;
   end;

   begin
      declare
         A : Statement_Type'Class := DB.Prepare ("SELECT FROM");
      begin
         A.Close;
         raise Program_Error with "invalid SQL accepted";
      end;
   exception
      when Database_Error => null;
   end;
   DB.Close;
   DB.Open;

   -- Native resources must be finalized on exception unwinding as well.
   begin
      declare
         A : Statement_Type'Class := DB.Prepare ("SELECT 42");
      begin
         A.Execute;
         Check (A.Next, "exception row");
         raise Expected_Error;
      end;
   exception
      when Expected_Error => null;
   end;
   DB.Close;
   DB.Open;

   -- Failed initialization of the second object must also finalize the first.
   begin
      declare
         A : Statement_Type'Class := DB.Prepare ("SELECT 1");
         B : Statement_Type'Class := DB.Prepare ("SELECT 1; SELECT 2");
      begin
         A.Close;
         B.Close;
         raise Program_Error with "failed construction accepted";
      end;
   exception
      when Statement_Error => null;
   end;
   DB.Close;
   DB.Open;

   for I in 1 .. 200 loop
      declare
         A : Statement_Type'Class := DB.Prepare ("SELECT ?");
      begin
         A.Set (1, Integer_Type (I));
         A.Execute;
         Check (A.Next, "stress row");
         Check (Integer_Type'(A.Get (1)) = Integer_Type (I), "stress result");
      end;
   end loop;
   DB.Close;
   DB.Close;
   DB.Open;
   DB.Close;

   declare
      Scoped : SQLite.SQLite_Type;
   begin
      Scoped.Open;
      Scoped.Execute ("CREATE TABLE scope_test (id INTEGER)");
      declare
         A : Statement_Type'Class := Scoped.Prepare ("SELECT 1");
      begin
         A.Execute;
         Check (A.Next, "scoped connection row");
      end;
   end;

   Put_Line ("SQLite build-in-place and lifetime tests passed");
end Test_Lifetime;
