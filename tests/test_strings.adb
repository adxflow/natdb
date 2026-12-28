with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Ada.Strings.UTF_Encoding.Wide_Wide_Strings;
with Ada.Text_IO; use Ada.Text_IO;
with NATDB.Backend; use NATDB.Backend;
with NATDB.Backend.Selected;

procedure Test_Strings is
   package UTF renames Ada.Strings.UTF_Encoding.Wide_Wide_Strings;

   DB : Selected.Database_Type;
   Count : Integer_Type := 0;

   function W (Code : Natural) return Wide_Wide_Character is
     (Wide_Wide_Character'Val (Code));

   function UTF8 (Value : Wide_Wide_String) return String is
     (UTF.Encode (Value));

   -- Source is ASCII; the expected UTF-8 is generated from code points.
   German : constant String := UTF8 ("Gr" & W (16#FC#) & W (16#DF#) & "e");
   Chinese : constant String := UTF8 (W (16#4E2D#) & W (16#6587#));
   Cyrillic : constant String :=
     UTF8 (W (16#041F#) & W (16#0440#) & W (16#0438#) & W (16#0432#)
           & W (16#0435#) & W (16#0442#));
   Arabic : constant String := UTF8 (W (16#0633#) & W (16#0644#)
                                      & W (16#0627#) & W (16#0645#));
   Emoji : constant String := UTF8 (W (16#1F600#) & W (16#1F680#));
   Combining : constant String := UTF8 ("cafe" & W (16#0301#));
   Long_Value : constant String (1 .. 1024) := (others => 'x');

   procedure Check (OK : Boolean; Message : String) is
   begin
      if not OK then
         raise Program_Error with Message;
      end if;
   end Check;

   procedure Exercise (Connection : in out Connection_Type'Class) is
   begin
      Connection.Execute ("CREATE TABLE natdb_strings "
                          & "(id INTEGER PRIMARY KEY, payload VARCHAR(2048))");
      Connection.Execute ("CREATE TABLE natdb_string_guard (id INTEGER PRIMARY KEY)");
      Connection.Execute ("INSERT INTO natdb_string_guard (id) VALUES (1)");

      declare
         Insert_Stmt : Statement_Type'Class :=
           Connection.Prepare ("INSERT INTO natdb_strings (id, payload) VALUES (?, ?)");
         Read_Stmt : Statement_Type'Class :=
           Connection.Prepare ("SELECT payload FROM natdb_strings WHERE id = ?");
         Search_Stmt : Statement_Type'Class :=
           Connection.Prepare ("SELECT id FROM natdb_strings WHERE payload = ?");
         -- A question mark inside a quoted literal or a comment is not a
         -- parameter marker. The doubled apostrophe is a SQL string escape.
         Markers : Statement_Type'Class :=
           Connection.Prepare
             ("SELECT 'literal ? ''quote''' AS marker FROM natdb_strings "
              & "/* ignored ? */ WHERE id = ? -- ignored ?" & ASCII.LF
              & "AND payload = ?");

         procedure Round_Trip (Label, Value : String) is
            Buffer : String (Value'Range) := Value;
         begin
            Count := Count + 1;
            Insert_Stmt.Set (1, Count);
            Insert_Stmt.Set (2, Buffer);

            -- Set must retain the bound bytes, independently of the caller's
            -- mutable buffer and regardless of its lower bound.
            Buffer := (others => '#');

            Insert_Stmt.Execute;
            Check (Insert_Stmt.Affected_Rows = 1, Label & ": insert count");
            Insert_Stmt.Reset;

            Read_Stmt.Set (1, Count);
            Read_Stmt.Execute;
            Check (Read_Stmt.Next, Label & ": missing row");
            Check (not Read_Stmt.Is_Null (1), Label & ": value became NULL");
            Check (Text_Type'(Read_Stmt.Get (1)) = Value,
                   Label & ": round-trip bytes differ");
            Check (not Read_Stmt.Next, Label & ": unexpected extra row");
            Read_Stmt.Reset;

            -- A value that looks like a SQL expression must still match only
            -- the exact stored data, not alter the WHERE condition.
            Search_Stmt.Set (1, Value);
            Search_Stmt.Execute;
            Check (Search_Stmt.Next, Label & ": bound lookup missing");
            Check (Integer_Type'(Search_Stmt.Get (1)) = Count,
                   Label & ": found wrong id");
            Check (not Search_Stmt.Next, Label & ": lookup matched extra rows");
            Search_Stmt.Reset;

            Markers.Set (1, Count);
            Markers.Set (2, Value);
            Markers.Execute;
            Check (Markers.Next, Label & ": parameter markers");
            Check (Text_Type'(Markers.Get (1)) = "literal ? 'quote'",
                   Label & ": SQL literal changed");
            Check (not Markers.Next, Label & ": marker extra row");
            Markers.Reset;
         end Round_Trip;

         Slice_Source : constant String (10 .. 25) := "xxslice-value-yy";
         Joined : Unbounded_String := To_Unbounded_String ("prefix");
      begin
         Round_Trip ("plain", "plain");
         Round_Trip ("empty", "");
         Round_Trip ("spaces", "  padded  ");
         Round_Trip ("apostrophe", "O'Connor");
         Round_Trip ("double quotes", "He said ""Hello""");
         Round_Trip ("backslashes", "C:\temp\new\file");
         Round_Trip ("control characters", "line1" & ASCII.LF & "line2"
                     & ASCII.CR & ASCII.HT & "end");
         Round_Trip ("punctuation", "!@#$%^&*()[]{};:?%_--/* */");
         Round_Trip ("German UTF-8", German);
         Round_Trip ("Chinese UTF-8", Chinese);
         Round_Trip ("Cyrillic UTF-8", Cyrillic);
         Round_Trip ("Arabic UTF-8", Arabic);
         Round_Trip ("emoji UTF-8", Emoji);
         Round_Trip ("combining UTF-8", Combining);
         Round_Trip ("mixed UTF-8", German & " | " & Chinese & " | " & Emoji);
         Round_Trip ("non-one-based slice", Slice_Source (12 .. 22));
         Append (Joined, " '");
         Append (Joined, German & " ""quoted""");
         Append (Joined, "\suffix");
         Round_Trip ("unbounded concatenation", To_String (Joined));
         Round_Trip ("long concatenation", Long_Value & "?" & German & Emoji);

         -- These are inert fixtures bound as data, never executed as raw SQL.
         Round_Trip ("SQL-looking condition", "' OR '1'='1");
         Round_Trip ("SQL-looking command",
                     "x'); DELETE FROM natdb_string_guard; --");
         Round_Trip ("SQL-looking mixed string",
                     German & "'; SELECT '?" & Emoji & "'; /* comment */");

         -- Empty text and SQL NULL must remain distinguishable.
         Insert_Stmt.Set (1, Count + 1);
         Insert_Stmt.Set_Null (2);
         Insert_Stmt.Execute;
         Check (Insert_Stmt.Affected_Rows = 1, "NULL insert count");
         Read_Stmt.Set (1, Count + 1);
         Read_Stmt.Execute;
         Check (Read_Stmt.Next and then Read_Stmt.Is_Null (1), "SQL NULL");
         Check (not Read_Stmt.Next, "NULL extra row");
         Count := Count + 1;
      end;

      declare
         Stmt : Statement_Type'Class :=
           Connection.Prepare ("SELECT COUNT(*) FROM natdb_strings");
      begin
         Stmt.Execute;
         Check (Stmt.Next, "row count missing");
         Check (Integer_Type'(Stmt.Get (1)) = Count, "unexpected row count");
      end;
      declare
         Stmt : Statement_Type'Class :=
           Connection.Prepare ("SELECT id FROM natdb_string_guard");
      begin
         Stmt.Execute;
         Check (Stmt.Next, "guard row was deleted");
         Check (Integer_Type'(Stmt.Get (1)) = 1, "guard row changed");
         Check (not Stmt.Next, "guard has extra rows");
      end;

      Connection.Execute ("DROP TABLE natdb_strings");
      Connection.Execute ("DROP TABLE natdb_string_guard");
   end Exercise;
begin
   DB.Open;
   Exercise (DB);
   DB.Close;
   Put_Line ("Selected database string and parameter safety tests passed:"
             & Integer_Type'Image (Count) & " cases");
end Test_Strings;
