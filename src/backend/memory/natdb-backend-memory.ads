------------------------------------------------------------------------------
--  NATDB - Native Ada Database Toolkit
--  Backend: Memory
--
--  SQL grammar reference: Microsoft ODBC SQL Minimum Grammar (SQL-92 subset)
--  https://learn.microsoft.com/en-us/sql/odbc/reference/appendixes/sql-minimum-grammar
--
--  Implements an initial subset of the reference grammar, not the ODBC API.
--  See MEMORY_SQL.md for supported syntax, extensions and limitations.
------------------------------------------------------------------------------

with Ada.Containers.Vectors;
with Ada.Finalization;
with Ada.Strings.Unbounded;

package NATDB.Backend.Memory is
   type Database_Type is new Ada.Finalization.Limited_Controlled
     and Connection_Type with private;

   overriding procedure Open (DB : in out Database_Type);
   -- Explicit file mode: save dirty data at Commit or successful Close.
   -- Finalization releases the connection but does not save unflushed data.
   procedure Open (DB : in out Database_Type; Filename : String);
   overriding function Is_Open (DB : Database_Type) return Boolean;
   overriding procedure Close (DB : in out Database_Type);
   overriding procedure Execute (DB : in out Database_Type; SQL : String);
   overriding function Prepare
     (DB : in out Database_Type; SQL : String) return Statement_Type'Class;
   overriding procedure Begin_Transaction (DB : in out Database_Type);
   overriding procedure Commit (DB : in out Database_Type);
   overriding procedure Rollback (DB : in out Database_Type);

private
   use Ada.Strings.Unbounded;

   type Value_Kind is
     (Unbound_Kind, Null_Kind, Integer_Kind, Float_Kind, Decimal_Kind,
      Boolean_Kind, Text_Kind, Time_Kind, Binary_Kind);
   subtype Data_Kind is Value_Kind range Integer_Kind .. Binary_Kind;
   package Byte_Vectors is new Ada.Containers.Vectors
     (Positive, Ada.Streams.Stream_Element, Ada.Streams."=");

   type Value_Type (Kind : Value_Kind := Null_Kind) is record
      case Kind is
         when Unbound_Kind | Null_Kind => null;
         when Integer_Kind => I : Integer_Type;
         when Float_Kind   => F : Float_Type;
         when Decimal_Kind => D : Decimal_Type;
         when Boolean_Kind => B : Boolean_Type;
         when Text_Kind    => T : Unbounded_String;
         when Time_Kind    => Stamp : Time_Type;
         when Binary_Kind  => Bytes : Byte_Vectors.Vector;
      end case;
   end record;
   Null_Value : constant Value_Type := (Kind => Null_Kind);
   Unbound_Value : constant Value_Type := (Kind => Unbound_Kind);

   package Value_Vectors is new Ada.Containers.Vectors (Positive, Value_Type);
   package Name_Vectors is new Ada.Containers.Vectors (Positive, Unbounded_String);
   package Index_Vectors is new Ada.Containers.Vectors (Positive, Positive);

   type Column_Type is record
      Name : Unbounded_String;
      Kind : Data_Kind := Integer_Kind;
      Max_Bytes : Natural := 0;
      Required : Boolean := False;
      Primary_Key : Boolean := False;
   end record;
   package Column_Vectors is new Ada.Containers.Vectors (Positive, Column_Type);
   subtype Row_Type is Value_Vectors.Vector;
   package Row_Vectors is new Ada.Containers.Vectors
     (Positive, Row_Type, Value_Vectors."=");
   type Table_Type is record
      Name    : Unbounded_String;
      Columns : Column_Vectors.Vector;
      Rows    : Row_Vectors.Vector;
   end record;
   package Table_Vectors is new Ada.Containers.Vectors (Positive, Table_Type);

   type Operand_Kind is (Literal, Parameter, Column_Reference);
   type Operand_Type (Kind : Operand_Kind := Literal) is record
      case Kind is
         when Literal => Item : Value_Type;
         when Parameter => Position : Positive;
         when Column_Reference => Name : Unbounded_String;
      end case;
   end record;
   package Operand_Vectors is new Ada.Containers.Vectors (Positive, Operand_Type);
   type Projection_Type is record
      Expr : Operand_Type;
      Alias_Name : Unbounded_String;
   end record;
   package Projection_Vectors is new Ada.Containers.Vectors (Positive, Projection_Type);
   type Sort_Key is record
      Name : Unbounded_String;
      Descending : Boolean := False;
   end record;
   package Sort_Vectors is new Ada.Containers.Vectors (Positive, Sort_Key);

   type Comparison is (Equal, Not_Equal, Less, Less_Equal, Greater, Greater_Equal);
   type Condition_Kind is (Compare, Is_Null_Test, Is_Not_Null_Test,
                           Logical_And, Logical_Or, Logical_Not);
   -- Each node refers only to earlier nodes in the arena. Zero means no WHERE.
   type Condition_Type (Kind : Condition_Kind := Compare) is record
      case Kind is
         when Compare =>
            Op : Comparison;
            Left, Right : Operand_Type;
         when Is_Null_Test | Is_Not_Null_Test =>
            Expr : Operand_Type;
         when Logical_And | Logical_Or =>
            L, R : Positive;
         when Logical_Not =>
            Child : Positive;
      end case;
   end record;
   package Condition_Vectors is new Ada.Containers.Vectors (Positive, Condition_Type);

   type Command_Kind is (Create_Table, Drop_Table, Insert_Row,
                         Select_Rows, Update_Rows, Delete_Rows);
   type Command_Type is record
      Kind : Command_Kind := Select_Rows;
      Table_Name : Unbounded_String;
      Columns : Column_Vectors.Vector;
      Names : Name_Vectors.Vector;
      Operands : Operand_Vectors.Vector;
      Projections : Projection_Vectors.Vector;
      All_Columns : Boolean := False;
      Count_Only : Boolean := False;
      Count_Name : Unbounded_String;
      Distinct : Boolean := False;
      Sort : Sort_Vectors.Vector;
      Conditions : Condition_Vectors.Vector;
      Root : Natural := 0;
      Parameter_Count : Natural := 0;
   end record;

   type Result_Type is record
      Columns : Name_Vectors.Vector;
      Rows : Row_Vectors.Vector;
      Affected : Natural := 0;
   end record;

   type Database_Type is new Ada.Finalization.Limited_Controlled
     and Connection_Type with record
      Handle : Natural := 0;
   end record;
   overriding procedure Finalize (DB : in out Database_Type);

   type Statement_State is (Ready, Running, At_Row, Exhausted, Failed, Closed);
   type Memory_Statement is new Ada.Finalization.Limited_Controlled
     and Statement_Type with record
      Handle : Natural := 0;
      State : Statement_State := Closed;
      Command : Command_Type;
      Bindings : Value_Vectors.Vector;
      Results : Result_Type;
      Row : Natural := 0;
   end record;

   overriding procedure Execute (Stmt : in out Memory_Statement);
   overriding function Next (Stmt : in out Memory_Statement) return Boolean;
   overriding procedure Reset (Stmt : in out Memory_Statement);
   overriding procedure Close (Stmt : in out Memory_Statement);
   overriding procedure Finalize (Stmt : in out Memory_Statement);

   overriding procedure Set
     (Stmt : in out Memory_Statement; Index : Parameter_Index; Value : Integer_Type);
   overriding procedure Set
     (Stmt : in out Memory_Statement; Index : Parameter_Index; Value : Float_Type);
   overriding procedure Set
     (Stmt : in out Memory_Statement; Index : Parameter_Index; Value : Decimal_Type);
   overriding procedure Set
     (Stmt : in out Memory_Statement; Index : Parameter_Index; Value : Boolean_Type);
   overriding procedure Set
     (Stmt : in out Memory_Statement; Index : Parameter_Index; Value : Text_Type);
   overriding procedure Set
     (Stmt : in out Memory_Statement; Index : Parameter_Index; Value : Time_Type);
   overriding procedure Set
     (Stmt : in out Memory_Statement; Index : Parameter_Index; Value : Binary_Type);
   overriding procedure Set_Null
     (Stmt : in out Memory_Statement; Index : Parameter_Index);

   overriding function Get
     (Stmt : Memory_Statement; Column : Column_Index) return Integer_Type;
   overriding function Get
     (Stmt : Memory_Statement; Column : Column_Index) return Float_Type;
   overriding function Get
     (Stmt : Memory_Statement; Column : Column_Index) return Decimal_Type;
   overriding function Get
     (Stmt : Memory_Statement; Column : Column_Index) return Boolean_Type;
   overriding function Get
     (Stmt : Memory_Statement; Column : Column_Index) return Text_Type;
   overriding function Get
     (Stmt : Memory_Statement; Column : Column_Index) return Time_Type;
   overriding function Get
     (Stmt : Memory_Statement; Column : Column_Index) return Binary_Type;
   overriding function Is_Null
     (Stmt : Memory_Statement; Column : Column_Index) return Boolean;

   overriding function Column_Count (Stmt : Memory_Statement) return Natural;
   overriding function Column_Name
     (Stmt : Memory_Statement; Column : Column_Index) return String;
   overriding function Affected_Rows (Stmt : Memory_Statement) return Natural;

end NATDB.Backend.Memory;
