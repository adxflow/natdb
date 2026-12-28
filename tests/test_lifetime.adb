with Ada.Text_IO; use Ada.Text_IO;
with NATDB.Backend; use NATDB.Backend;
with NATDB.Backend.SQLite;

procedure Test_Lifetime is
   DB : SQLite.SQLite_Type;
   A, B : Statement_Access;

   procedure Check (OK : Boolean; Message : String) is
   begin
      if not OK then raise Program_Error with Message; end if;
   end Check;
begin
   Release (A);
   DB.Open;
   A := DB.Prepare ("SELECT ?");
   B := DB.Prepare ("SELECT 2");

   begin
      A.Set (2, Integer_Type'(1));
      raise Program_Error with "invalid parameter accepted";
   exception
      when Statement_Error => null;
   end;
   begin
      DB.Close;
      raise Program_Error with "closed with active statement";
   exception
      when Connection_Error => null;
   end;
   Check (DB.Is_Open, "failed close must preserve connection");
   A.Set (1, Integer_Type'(42));
   A.Execute;
   B.Execute;
   Check (B.Next and then Integer_Type'(B.Get (1)) = 2, "independent statement B");
   Check (A.Next and then Integer_Type'(A.Get (1)) = 42, "independent statement A");

   A.Close;
   Release (A);
   Release (A);
   Check (A = null, "release clears pointer");
   Release (B);

   begin
      A := DB.Prepare ("SELECT 1; SELECT 2");
      raise Program_Error with "multiple statements accepted";
   exception
      when Statement_Error => null;
   end;
   begin
      A := DB.Prepare ("SELECT FROM");
      raise Program_Error with "invalid SQL accepted";
   exception
      when Database_Error => null;
   end;
   for I in 1 .. 200 loop
      A := DB.Prepare ("SELECT ?");
      A.Set (1, Integer_Type (I));
      A.Execute;
      Check (A.Next, "stress row");
      Check (Integer_Type'(A.Get (1)) = Integer_Type (I), "stress result");
      Release (A);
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
   end;

   Put_Line ("SQLite lifetime tests passed");
exception
   when others =>
      Release (A);
      Release (B);
      raise;
end Test_Lifetime;
