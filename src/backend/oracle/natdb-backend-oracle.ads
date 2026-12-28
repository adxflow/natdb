------------------------------------------------------------------------------
--  NATDB - Native Ada Database Toolkit
--  Backend: Oracle Database
--
--  NATDB version:       0.1.0 (development)
--  Native library:      Oracle Call Interface (libclntsh)
--  OCI API target:      Oracle Instant Client 19c or newer, Linux SDK
--  Binding:             C imports through natdb_oracle_native.c
--  Verification:        Oracle client/server build and tests pending.
--
--  Recommended SQL column types and native parameter bindings
--
--  NATDB type       Oracle type           OCI external type
--  ---------------- --------------------- --------------------
--  Integer_Type     NUMBER(19,0)          SQLT_INT (int64_t)
--  Float_Type       BINARY_DOUBLE         SQLT_BDOUBLE (double)
--  Decimal_Type     NUMBER(18,8)          SQLT_CHR (decimal text)
--  Text_Type        VARCHAR2 / CLOB       SQLT_CHR / SQLT_CLOB
--  Time_Type        TIMESTAMP(9)          SQLT_TIMESTAMP
--  Binary_Type      BLOB                  SQLT_BLOB
--  Boolean_Type     NUMBER(1,0)           SQLT_INT (0 or 1)
--  NULL             NULL                  SQLT_CHR, indicator -1
--
--  OCI client character set: AL32UTF8. Use an AL32UTF8 database.
--  Nonempty text up to 4000 bytes binds as SQLT_CHR; empty or
--  larger values use temporary CLOBs. Use CLOB whenever empty text
--  must remain distinct from NULL. VARCHAR2 cannot represent empty text:
--  Oracle can convert an empty CLOB to NULL when assigned to VARCHAR2.
--  BLOB parameters, including empty values, use temporary LOB locators.
--  TIMESTAMP(9) preserves UTC wall time with nanosecond precision.
--  Oracle SQL dialect and native column limits still apply.
------------------------------------------------------------------------------

with Ada.Finalization;
with System;

package NATDB.Backend.Oracle is

   type Oracle_Type is new Ada.Finalization.Limited_Controlled
     and Connection_Type with private;

   -- Parameterless Open uses NATDB_ORACLE_* environment variables.
   overriding procedure Open (DB : in out Oracle_Type);
   procedure Open
     (DB : in out Oracle_Type;
      Host, User, Password, Service : String;
      Port : Positive := 1521);

   overriding function Is_Open
     (DB : Oracle_Type) return Boolean;
   overriding procedure Close (DB : in out Oracle_Type);
   overriding procedure Execute (DB : in out Oracle_Type; SQL : String);
   overriding function Prepare
     (DB : in out Oracle_Type; SQL : String) return Statement_Type'Class;
   overriding procedure Begin_Transaction (DB : in out Oracle_Type);
   overriding procedure Commit (DB : in out Oracle_Type);
   overriding procedure Rollback (DB : in out Oracle_Type);

   -- Common concrete type name exposed by each selected backend.
   subtype Database_Type is Oracle_Type;

private

   type Oracle_Type is new Ada.Finalization.Limited_Controlled
     and Connection_Type with record
      Handle : System.Address := System.Null_Address;
   end record;

   overriding procedure Finalize (DB : in out Oracle_Type);

   type Statement_State is (Ready, Running, At_Row, Exhausted, Failed, Closed);

   type Oracle_Statement is new Ada.Finalization.Limited_Controlled
     and Statement_Type with record
      Handle    : System.Address := System.Null_Address;
      State     : Statement_State := Closed;
      Count     : Natural := 0;
   end record;

   overriding procedure Execute (Stmt : in out Oracle_Statement);
   overriding function Next (Stmt : in out Oracle_Statement) return Boolean;
   overriding procedure Reset (Stmt : in out Oracle_Statement);
   overriding procedure Close (Stmt : in out Oracle_Statement);
   overriding procedure Finalize (Stmt : in out Oracle_Statement);

   overriding procedure Set
     (Stmt : in out Oracle_Statement; Index : Parameter_Index; Value : Integer_Type);
   overriding procedure Set
     (Stmt : in out Oracle_Statement; Index : Parameter_Index; Value : Float_Type);
   overriding procedure Set
     (Stmt : in out Oracle_Statement; Index : Parameter_Index; Value : Decimal_Type);
   overriding procedure Set
     (Stmt : in out Oracle_Statement; Index : Parameter_Index; Value : Boolean_Type);
   overriding procedure Set
     (Stmt : in out Oracle_Statement; Index : Parameter_Index; Value : Text_Type);
   overriding procedure Set
     (Stmt : in out Oracle_Statement; Index : Parameter_Index; Value : Time_Type);
   overriding procedure Set
     (Stmt : in out Oracle_Statement; Index : Parameter_Index; Value : Binary_Type);
   overriding procedure Set_Null
     (Stmt : in out Oracle_Statement; Index : Parameter_Index);

   overriding function Get
     (Stmt : Oracle_Statement; Column : Column_Index) return Integer_Type;
   overriding function Get
     (Stmt : Oracle_Statement; Column : Column_Index) return Float_Type;
   overriding function Get
     (Stmt : Oracle_Statement; Column : Column_Index) return Decimal_Type;
   overriding function Get
     (Stmt : Oracle_Statement; Column : Column_Index) return Boolean_Type;
   overriding function Get
     (Stmt : Oracle_Statement; Column : Column_Index) return Text_Type;
   overriding function Get
     (Stmt : Oracle_Statement; Column : Column_Index) return Time_Type;
   overriding function Get
     (Stmt : Oracle_Statement; Column : Column_Index) return Binary_Type;
   overriding function Is_Null
     (Stmt : Oracle_Statement; Column : Column_Index) return Boolean;

   overriding function Column_Count (Stmt : Oracle_Statement) return Natural;
   overriding function Column_Name
     (Stmt : Oracle_Statement; Column : Column_Index) return String;
   overriding function Affected_Rows (Stmt : Oracle_Statement) return Natural;

end NATDB.Backend.Oracle;
