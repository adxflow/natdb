------------------------------------------------------------------------------
--  NATDB - Native Ada Database Toolkit
--  Backend: SQLite
--
--  NATDB version:       0.1.0 (development)
--  Native library:      SQLite C library (libsqlite3)
--  C API version:       SQLite 3.37.0 or later
--  Linker:              -lsqlite3
--  Binding:             Direct C imports in natdb-backend-sqlite.adb
--
--  SQLite 3.37.0 is the minimum required version for sqlite3_changes64.
--  Linux SQLite tests passed at a29135c and 5862064 (both assertion modes),
--  including the newer Open extension. The exact installed SQLite library
--  version was not reported.
--
--  NATDB data type mapping (recommended SQLite column declarations)
--
--  NATDB type           SQLite type
--  -------------------  ----------------------
--  Integer_Type         INTEGER
--  Float_Type           REAL
--  Decimal_Type         TEXT
--  Text_Type            TEXT
--  Time_Type            TEXT
--  Binary_Type          BLOB
--  Boolean_Type         INTEGER (0 or 1)
--  NULL                 NULL (Set_Null / Is_Null)
--
--  Use TEXT affinity for Decimal_Type to preserve all 18 digits and
--  8 fractional digits without binary floating-point conversion.
--  Time_Type      uses UTC date/time text with Ada.Calendar precision.
--  Text uses UTF-8 bytes with explicit lengths, including embedded NUL.
--  Empty text and empty blobs are distinct from SQL NULL.
--
--  Native C parameter bindings
--
--  NATDB type           SQLite C function       C value / representation
--  -------------------  ----------------------  ------------------------
--  Integer_Type         sqlite3_bind_int64      sqlite3_int64
--  Float_Type           sqlite3_bind_double     double
--  Decimal_Type         sqlite3_bind_text       Decimal text
--  Text_Type            sqlite3_bind_text       UTF-8 bytes
--  Time_Type            sqlite3_bind_text       UTC date/time text
--  Binary_Type          sqlite3_bind_blob       Binary bytes
--  Boolean_Type         sqlite3_bind_int64      sqlite3_int64 (0 or 1)
--  NULL                 sqlite3_bind_null       No value
--
--  Text and binary values use explicit int byte lengths and
--  SQLITE_TRANSIENT. Empty binary values use sqlite3_bind_zeroblob
--  with a zero length instead of a NULL pointer.
------------------------------------------------------------------------------

with Ada.Finalization;
with System;

package NATDB.Backend.SQLite is

   type SQLite_Type is new Ada.Finalization.Limited_Controlled
     and Connection_Type with private;

   overriding procedure Open (DB : in out SQLite_Type);
   procedure Open
     (DB : in out SQLite_Type; Filename : String);

   overriding function Is_Open
     (DB : SQLite_Type) return Boolean;
   overriding procedure Close (DB : in out SQLite_Type);
   overriding procedure Execute (DB : in out SQLite_Type; SQL : String);
   overriding function Prepare
     (DB : in out SQLite_Type; SQL : String) return Statement_Type'Class;
   overriding procedure Begin_Transaction (DB : in out SQLite_Type);
   overriding procedure Commit (DB : in out SQLite_Type);
   overriding procedure Rollback (DB : in out SQLite_Type);

   -- Common concrete type name exposed by each selected backend.
   subtype Database_Type is SQLite_Type;

private

   type SQLite_Type is new Ada.Finalization.Limited_Controlled
     and Connection_Type with record
      Handle : System.Address := System.Null_Address;
   end record;

   overriding procedure Finalize (DB : in out SQLite_Type);

   type Statement_State is (Ready, Pending_Row, At_Row, Exhausted, Failed, Closed);

   type SQLite_Statement is new Ada.Finalization.Limited_Controlled
     and Statement_Type with record
      DB_Handle : System.Address := System.Null_Address;
      Handle    : System.Address := System.Null_Address;
      State     : Statement_State := Closed;
      Count     : Natural := 0;
      Changed   : Boolean := False;
   end record;

   overriding procedure Execute (Stmt : in out SQLite_Statement);
   overriding function Next (Stmt : in out SQLite_Statement) return Boolean;
   overriding procedure Reset (Stmt : in out SQLite_Statement);
   overriding procedure Close (Stmt : in out SQLite_Statement);
   overriding procedure Finalize (Stmt : in out SQLite_Statement);

   overriding procedure Set
     (Stmt : in out SQLite_Statement; Index : Parameter_Index; Value : Integer_Type);
   overriding procedure Set
     (Stmt : in out SQLite_Statement; Index : Parameter_Index; Value : Float_Type);
   overriding procedure Set
     (Stmt : in out SQLite_Statement; Index : Parameter_Index; Value : Decimal_Type);
   overriding procedure Set
     (Stmt : in out SQLite_Statement; Index : Parameter_Index; Value : Boolean_Type);
   overriding procedure Set
     (Stmt : in out SQLite_Statement; Index : Parameter_Index; Value : Text_Type);
   overriding procedure Set
     (Stmt : in out SQLite_Statement; Index : Parameter_Index; Value : Time_Type);
   overriding procedure Set
     (Stmt : in out SQLite_Statement; Index : Parameter_Index; Value : Binary_Type);
   overriding procedure Set_Null
     (Stmt : in out SQLite_Statement; Index : Parameter_Index);

   overriding function Get
     (Stmt : SQLite_Statement; Column : Column_Index) return Integer_Type;
   overriding function Get
     (Stmt : SQLite_Statement; Column : Column_Index) return Float_Type;
   overriding function Get
     (Stmt : SQLite_Statement; Column : Column_Index) return Decimal_Type;
   overriding function Get
     (Stmt : SQLite_Statement; Column : Column_Index) return Boolean_Type;
   overriding function Get
     (Stmt : SQLite_Statement; Column : Column_Index) return Text_Type;
   overriding function Get
     (Stmt : SQLite_Statement; Column : Column_Index) return Time_Type;
   overriding function Get
     (Stmt : SQLite_Statement; Column : Column_Index) return Binary_Type;
   overriding function Is_Null
     (Stmt : SQLite_Statement; Column : Column_Index) return Boolean;

   overriding function Column_Count (Stmt : SQLite_Statement) return Natural;
   overriding function Column_Name
     (Stmt : SQLite_Statement; Column : Column_Index) return String;
   overriding function Affected_Rows (Stmt : SQLite_Statement) return Natural;

end NATDB.Backend.SQLite;
