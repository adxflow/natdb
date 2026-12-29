with Interfaces;
with Interfaces.C;
with Interfaces.C.Strings;
with System;
with System.Storage_Elements;

private package NATDB.Backend.SQLite.Native is

   package C renames Interfaces.C;
   package CS renames Interfaces.C.Strings;
   package SSE renames System.Storage_Elements;

   OK : constant C.int := 0;
   Row_Code : constant C.int := 100;
   Done_Code : constant C.int := 101;
   Int_Code : constant C.int := 1;
   Float_Code : constant C.int := 2;
   Text_Code : constant C.int := 3;
   Blob_Code : constant C.int := 4;
   Null_Code : constant C.int := 5;
   Transient : constant System.Address :=
     SSE.To_Address (SSE.Integer_Address'Last);

   function Open
     (Filename : System.Address; DB : access System.Address;
      Flags : C.int; VFS : System.Address) return C.int
     with Import, Convention => C, External_Name => "sqlite3_open_v2";
   function Close (DB : System.Address) return C.int
     with Import, Convention => C, External_Name => "sqlite3_close";
   function Close_V2 (DB : System.Address) return C.int
     with Import, Convention => C, External_Name => "sqlite3_close_v2";
   function Error (DB : System.Address) return CS.chars_ptr
     with Import, Convention => C, External_Name => "sqlite3_errmsg";
   function Timeout (DB : System.Address; MS : C.int) return C.int
     with Import, Convention => C, External_Name => "sqlite3_busy_timeout";
   function Prepare
     (DB, SQL : System.Address; Length : C.int;
      Stmt : access System.Address; Tail : access CS.chars_ptr) return C.int
     with Import, Convention => C, External_Name => "sqlite3_prepare_v2";
   function Finalize (Stmt : System.Address) return C.int
     with Import, Convention => C, External_Name => "sqlite3_finalize";
   function Reset (Stmt : System.Address) return C.int
     with Import, Convention => C, External_Name => "sqlite3_reset";
   function Clear (Stmt : System.Address) return C.int
     with Import, Convention => C, External_Name => "sqlite3_clear_bindings";
   function Parameter_Count (Stmt : System.Address) return C.int
     with Import, Convention => C, External_Name => "sqlite3_bind_parameter_count";
   function Bind_Int
     (Stmt : System.Address; Index : C.int; Value : Interfaces.Integer_64)
      return C.int
     with Import, Convention => C, External_Name => "sqlite3_bind_int64";
   function Bind_Real
     (Stmt : System.Address; Index : C.int; Value : C.double) return C.int
     with Import, Convention => C, External_Name => "sqlite3_bind_double";
   function Bind_Text
     (Stmt : System.Address; Index : C.int; Value : System.Address;
      Length : C.int; Destructor : System.Address) return C.int
     with Import, Convention => C, External_Name => "sqlite3_bind_text";
   function Bind_Blob
     (Stmt : System.Address; Index : C.int; Value : System.Address;
      Length : C.int; Destructor : System.Address) return C.int
     with Import, Convention => C, External_Name => "sqlite3_bind_blob";
   function Bind_Zero_Blob
     (Stmt : System.Address; Index, Length : C.int) return C.int
     with Import, Convention => C, External_Name => "sqlite3_bind_zeroblob";
   function Bind_Null (Stmt : System.Address; Index : C.int) return C.int
     with Import, Convention => C, External_Name => "sqlite3_bind_null";
   function Step (Stmt : System.Address) return C.int
     with Import, Convention => C, External_Name => "sqlite3_step";
   function Column_Count (Stmt : System.Address) return C.int
     with Import, Convention => C, External_Name => "sqlite3_column_count";
   function Column_Name (Stmt : System.Address; Column : C.int)
      return CS.chars_ptr
     with Import, Convention => C, External_Name => "sqlite3_column_name";
   function Column_Type (Stmt : System.Address; Column : C.int) return C.int
     with Import, Convention => C, External_Name => "sqlite3_column_type";
   function Column_Int (Stmt : System.Address; Column : C.int)
      return Interfaces.Integer_64
     with Import, Convention => C, External_Name => "sqlite3_column_int64";
   function Column_Real (Stmt : System.Address; Column : C.int)
      return C.double
     with Import, Convention => C, External_Name => "sqlite3_column_double";
   function Column_Text (Stmt : System.Address; Column : C.int)
      return System.Address
     with Import, Convention => C, External_Name => "sqlite3_column_text";
   function Column_Blob (Stmt : System.Address; Column : C.int)
      return System.Address
     with Import, Convention => C, External_Name => "sqlite3_column_blob";
   function Column_Bytes (Stmt : System.Address; Column : C.int)
      return C.int
     with Import, Convention => C, External_Name => "sqlite3_column_bytes";
   function Changes (DB : System.Address) return Interfaces.Integer_64
     with Import, Convention => C, External_Name => "sqlite3_changes64";
   function Total_Changes (DB : System.Address) return Interfaces.Integer_64
     with Import, Convention => C, External_Name => "sqlite3_total_changes64";
   function Readonly (Stmt : System.Address) return C.int
     with Import, Convention => C, External_Name => "sqlite3_stmt_readonly";
   function Autocommit (DB : System.Address) return C.int
     with Import, Convention => C, External_Name => "sqlite3_get_autocommit";
   function Copy_Bytes (Destination, Source : System.Address; Length : C.size_t)
      return System.Address
     with Import, Convention => C, External_Name => "memcpy";

end NATDB.Backend.SQLite.Native;
