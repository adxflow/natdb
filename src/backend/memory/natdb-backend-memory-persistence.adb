with Ada.Containers;
with Ada.Directories;
with Ada.Exceptions;
with Ada.Streams.Stream_IO;
with NATDB.Backend.Memory.Storage;
with NATDB.Backend.Memory.Values;

package body NATDB.Backend.Memory.Persistence is
   package IO renames Ada.Streams.Stream_IO;
   package FS renames Ada.Directories;
   use type Ada.Containers.Count_Type;
   use type FS.File_Kind;

   -- Version 1 intentionally uses the compiler's native Ada stream encoding.
   -- It is for local trusted databases, not an interchange format.
   Header : constant String := "NATDB-MEM-001";
   Trailer : constant String := "NATDB-END-001";

   procedure Quiet_Close (File : in out IO.File_Type) is
   begin
      if IO.Is_Open (File) then
         IO.Close (File);
      end if;
   exception
      when others => null;
   end Quiet_Close;

   function Path (Filename : String) return String is
      function Ends_With (Suffix : String) return Boolean is
        (Filename'Length >= Suffix'Length and then
         Filename (Filename'Last - Suffix'Length + 1 .. Filename'Last) = Suffix);
   begin
      if Filename'Length = 0 or else Ends_With (".tmp") or else Ends_With (".bak") then
         raise Connection_Error with "Empty or reserved Memory database filename";
      end if;
      for C of Filename loop
         if C = ASCII.NUL then
            raise Connection_Error with "NUL in Memory database filename";
         end if;
      end loop;
      declare
         Name : constant String := FS.Full_Name (Filename);
         Parent : constant String := FS.Containing_Directory (Name);
      begin
         if not FS.Exists (Parent) or else FS.Kind (Parent) /= FS.Directory then
            raise Connection_Error with "Memory database directory does not exist: " & Parent;
         end if;
         return Name;
      end;
   exception
      when E : others =>
         raise Connection_Error with "Memory path: " & Ada.Exceptions.Exception_Message (E);
   end Path;

   procedure Ordinary (Name : String) is
   begin
      if FS.Exists (Name) and then FS.Kind (Name) /= FS.Ordinary_File then
         raise Database_Error with "Not an ordinary file: " & Name;
      end if;
   end Ordinary;

   procedure Validate (Tables : Table_Vectors.Vector) is
   begin
      for J in Tables.First_Index .. Tables.Last_Index loop
         declare
            T : constant Table_Vectors.Constant_Reference_Type :=
              Tables.Constant_Reference (J);
            Keys : Natural := 0;
         begin
            if Length (T.Name) = 0 or else T.Columns.Is_Empty
              or else Storage.Find_Table (Tables, T.Name) /= J
            then
               raise Database_Error with "Invalid or duplicate table";
            end if;
            for K in T.Columns.First_Index .. T.Columns.Last_Index loop
               declare
                  C : constant Column_Vectors.Constant_Reference_Type :=
                    T.Columns.Constant_Reference (K);
               begin
                  if Length (C.Name) = 0 or else Storage.Find_Column (T, C.Name) /= K then
                     raise Database_Error with "Invalid or duplicate column";
                  end if;
                  if C.Primary_Key then
                     Keys := Keys + 1;
                     if not C.Required or else Keys > 1 then
                        raise Database_Error with "Invalid primary key";
                     end if;
                  end if;
                  if (C.Kind = Text_Kind) /= (C.Max_Bytes > 0) then
                     raise Database_Error with "Invalid column size";
                  end if;
               end;
            end loop;
            for R of T.Rows loop
               if R.Length /= T.Columns.Length then
                  raise Database_Error with "Invalid row width";
               end if;
               for K in R.First_Index .. R.Last_Index loop
                  declare
                     C : constant Column_Vectors.Constant_Reference_Type :=
                       T.Columns.Constant_Reference (K);
                     V : constant Value_Vectors.Constant_Reference_Type :=
                       R.Constant_Reference (K);
                  begin
                     if V.Kind = Null_Kind then
                        if C.Required then
                           raise Database_Error with "NULL in required column";
                        end if;
                     elsif V.Kind /= C.Kind then
                        raise Database_Error with "Invalid stored value type";
                     elsif V.Kind = Text_Kind and then Length (V.T) > C.Max_Bytes then
                        raise Database_Error with "Invalid stored text length";
                     elsif V.Kind = Float_Kind then
                        declare
                           Checked : constant Value_Type := Values.Make (V.F);
                           pragma Unreferenced (Checked);
                        begin
                           null;
                        end;
                     end if;
                  end;
               end loop;
            end loop;
            Storage.Validate_Rows (T.Columns, T.Rows);
         end;
      end loop;
   end Validate;

   function Read_File (Name : String) return Table_Vectors.Vector is
      File : IO.File_Type;
      Magic : String (Header'Range);
      Ending : String (Trailer'Range);
      Result : Table_Vectors.Vector;
   begin
      Ordinary (Name);
      IO.Open (File, IO.In_File, Name);
      declare
         Stream : constant IO.Stream_Access := IO.Stream (File);
      begin
         String'Read (Stream, Magic);
         if Magic /= Header then
            raise Database_Error with "Invalid or unsupported Memory database format";
         end if;
         Result := Table_Vectors.Vector'Input (Stream);
         String'Read (Stream, Ending);
         if Ending /= Trailer or else not IO.End_Of_File (File) then
            raise Database_Error with "Invalid Memory database trailer";
         end if;
      end;
      IO.Close (File);
      Validate (Result);
      return Result;
   exception
      when others =>
         Quiet_Close (File);
         raise;
   end Read_File;

   procedure Load
     (Filename : String;
      Tables   : out Table_Vectors.Vector;
      Exists   : out Boolean)
   is
      Backup : constant String := Filename & ".bak";
      Temp : constant String := Filename & ".tmp";
   begin
      Tables.Clear;
      Exists := True;
      if FS.Exists (Filename) then
         -- Never silently replace a corrupt or unsupported primary file.
         Tables := Read_File (Filename);
      elsif FS.Exists (Backup) then
         Tables := Read_File (Backup);
         FS.Rename (Backup, Filename);
      elsif FS.Exists (Temp) then
         raise Database_Error with "Uncommitted temporary database; inspect " & Temp;
      else
         Exists := False;
      end if;
   exception
      when E : others =>
         raise Connection_Error with "Memory load " & Filename & ": "
           & Ada.Exceptions.Exception_Message (E);
   end Load;

   procedure Save (Filename : String; Tables : Table_Vectors.Vector) is
      Temp : constant String := Filename & ".tmp";
      Backup : constant String := Filename & ".bak";
      File : IO.File_Type;
      Created : Boolean := False;
      Moved_Old : Boolean := False;
   begin
      Ordinary (Filename);
      Ordinary (Backup);
      Ordinary (Temp);

      -- A previous failed publication may have left only the old backup.
      if not FS.Exists (Filename) and then FS.Exists (Backup) then
         declare
            Previous : constant Table_Vectors.Vector := Read_File (Backup);
            pragma Unreferenced (Previous);
         begin
            FS.Rename (Backup, Filename);
         end;
      end if;

      if FS.Exists (Temp) then
         if not FS.Exists (Filename) then
            raise Database_Error with "Uncommitted temporary database; inspect " & Temp;
         end if;
         -- The sidecar names are reserved for this database. The main
         -- snapshot remains intact when discarding a stale temporary file.
         FS.Delete_File (Temp);
      end if;

      IO.Create (File, IO.Out_File, Temp);
      Created := True;
      declare
         Stream : constant IO.Stream_Access := IO.Stream (File);
      begin
         String'Write (Stream, Header);
         Table_Vectors.Vector'Output (Stream, Tables);
         String'Write (Stream, Trailer);
      end;
      IO.Close (File);

      -- Standard Ada Rename does not replace an existing target. Keep the
      -- previous complete snapshot as a backup throughout publication.
      if FS.Exists (Filename) then
         if FS.Exists (Backup) then
            FS.Delete_File (Backup);
         end if;
         FS.Rename (Filename, Backup);
         Moved_Old := True;
      end if;
      FS.Rename (Temp, Filename);
      Created := False;
   exception
      when E : others =>
         Quiet_Close (File);
         if Moved_Old then
            begin
               if not FS.Exists (Filename) then
                  FS.Rename (Backup, Filename);
               end if;
            exception
               when others => null; -- Load can recover the preserved backup.
            end;
         end if;
         if Created then
            begin
               if FS.Exists (Temp) then
                  FS.Delete_File (Temp);
               end if;
            exception
               when others => null;
            end;
         end if;
         raise Database_Error with "Memory save " & Filename & ": "
           & Ada.Exceptions.Exception_Message (E);
   end Save;
end NATDB.Backend.Memory.Persistence;
