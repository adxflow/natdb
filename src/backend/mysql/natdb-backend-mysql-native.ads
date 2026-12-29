with Interfaces;
with Interfaces.C;
with Interfaces.C.Strings;
with System;

private package NATDB.Backend.MySQL.Native is

   package C renames Interfaces.C;
   package CS renames Interfaces.C.Strings;

   -- Only the native adapter sees the client-specific MYSQL_BIND layout.
   -- The adapter uses the installed MySQL or MariaDB Connector/C headers.
   function Open
     (Host, User, Password, Database : System.Address;
      Port : C.unsigned; Error : System.Address) return System.Address
     with Import, Convention => C, External_Name => "natdb_mysql_open";
   function Close (DB : System.Address) return C.int
     with Import, Convention => C, External_Name => "natdb_mysql_close";
   procedure Abandon (DB : System.Address)
     with Import, Convention => C, External_Name => "natdb_mysql_abandon";
   function DB_Error (DB : System.Address) return CS.chars_ptr
     with Import, Convention => C, External_Name => "natdb_mysql_db_error";
   function Stmt_Error (Stmt : System.Address) return CS.chars_ptr
     with Import, Convention => C, External_Name => "natdb_mysql_stmt_error";
   function Query
     (DB, SQL : System.Address; Length : C.unsigned_long) return C.int
     with Import, Convention => C, External_Name => "natdb_mysql_query";
   function Prepare
     (DB, SQL : System.Address; Length : C.unsigned_long) return System.Address
     with Import, Convention => C, External_Name => "natdb_mysql_prepare";
   procedure Stmt_Close (Stmt : System.Address)
     with Import, Convention => C, External_Name => "natdb_mysql_stmt_close";
   function Alive (Stmt : System.Address) return C.int
     with Import, Convention => C, External_Name => "natdb_mysql_stmt_alive";
   function Parameter_Count (Stmt : System.Address) return C.unsigned_long
     with Import, Convention => C, External_Name => "natdb_mysql_param_count";
   function Column_Count (Stmt : System.Address) return C.unsigned
     with Import, Convention => C, External_Name => "natdb_mysql_column_count";
   function Bind_Integer
     (Stmt : System.Address; Index : C.unsigned_long; Value : Interfaces.Integer_64)
      return C.int
     with Import, Convention => C, External_Name => "natdb_mysql_bind_integer";
   function Bind_Real
     (Stmt : System.Address; Index : C.unsigned_long; Value : C.double) return C.int
     with Import, Convention => C, External_Name => "natdb_mysql_bind_real";
   function Bind_Text
     (Stmt : System.Address; Index : C.unsigned_long; Value : System.Address;
      Length : C.unsigned_long) return C.int
     with Import, Convention => C, External_Name => "natdb_mysql_bind_text";
   function Bind_Binary
     (Stmt : System.Address; Index : C.unsigned_long; Value : System.Address;
      Length : C.unsigned_long) return C.int
     with Import, Convention => C, External_Name => "natdb_mysql_bind_binary";
   function Bind_Null
     (Stmt : System.Address; Index : C.unsigned_long) return C.int
     with Import, Convention => C, External_Name => "natdb_mysql_bind_null";
   function All_Bound (Stmt : System.Address) return C.int
     with Import, Convention => C, External_Name => "natdb_mysql_all_bound";
   function Execute (Stmt : System.Address) return C.int
     with Import, Convention => C, External_Name => "natdb_mysql_stmt_execute";
   function Next (Stmt : System.Address) return C.int
     with Import, Convention => C, External_Name => "natdb_mysql_stmt_next";
   function Reset (Stmt : System.Address) return C.int
     with Import, Convention => C, External_Name => "natdb_mysql_stmt_reset";
   function Affected_Rows (Stmt : System.Address) return Interfaces.Unsigned_64
     with Import, Convention => C, External_Name => "natdb_mysql_affected_rows";
   function Column_Name
     (Stmt : System.Address; Column : C.unsigned) return CS.chars_ptr
     with Import, Convention => C, External_Name => "natdb_mysql_column_name";
   function Kind (Stmt : System.Address; Column : C.unsigned) return C.int
     with Import, Convention => C, External_Name => "natdb_mysql_column_kind";
   function Read_Integer
     (Stmt : System.Address; Column : C.unsigned; Value : access Interfaces.Integer_64)
      return C.int
     with Import, Convention => C, External_Name => "natdb_mysql_read_integer";
   function Read_Real
     (Stmt : System.Address; Column : C.unsigned) return C.double
     with Import, Convention => C, External_Name => "natdb_mysql_read_real";
   function Length (Stmt : System.Address; Column : C.unsigned)
      return C.unsigned_long
     with Import, Convention => C, External_Name => "natdb_mysql_column_length";
   function Read
     (Stmt : System.Address; Column : C.unsigned; Buffer : System.Address;
      Length : C.unsigned_long) return C.int
     with Import, Convention => C, External_Name => "natdb_mysql_read_column";

   Null_Code      : constant C.int := 0;
   Integer_Code   : constant C.int := 1;
   Real_Code      : constant C.int := 2;
   Decimal_Code   : constant C.int := 3;
   Text_Code      : constant C.int := 4;
   Timestamp_Code : constant C.int := 5;
   Binary_Code    : constant C.int := 6;

end NATDB.Backend.MySQL.Native;
