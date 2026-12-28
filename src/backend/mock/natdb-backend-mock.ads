------------------------------------------------------------------------------
--  NATDB - Native Ada Database Toolkit
--  Backend: Mock (test double, not a SQL engine)
--
--  NATDB version:       0.1.0 (development)
--  Native library:      None (Ada standard library only)
--  Storage:             In-memory scripted expectations and results
------------------------------------------------------------------------------
with Ada.Calendar;
with Ada.Containers.Vectors;
with Ada.Finalization;
with Ada.Strings.Unbounded;

package NATDB.Backend.Mock is

   type Mock_Type is new Ada.Finalization.Limited_Controlled
     and Connection_Type with private;

   -- Test fixtures only; the common NATDB interface has no value wrapper.
   type Value_Type is private;
   Null_Value : constant Value_Type;

   function To_Value (Item : Integer_Type) return Value_Type;
   function To_Value (Item : Real_Type) return Value_Type;
   function To_Value (Item : Decimal_Type) return Value_Type;
   function To_Value (Item : Boolean) return Value_Type;
   function To_Value (Item : Text_Type) return Value_Type;
   function To_Value (Item : Timestamp_Type) return Value_Type;
   function To_Value (Item : Binary_Type) return Value_Type;

   type Value_List is array (Positive range <>) of Value_Type;
   type Name_List is array (Positive range <>) of Ada.Strings.Unbounded.Unbounded_String;
   No_Values : constant Value_List (1 .. 0);
   No_Names  : constant Name_List (1 .. 0);

   -- Script each Prepare (including connection.Execute) in FIFO order.
   -- Bindings must match exactly; result rows are supplied with Add_Row.
   -- A reset/re-execute uses the same script. Verify rejects unused scripts.
   procedure Expect
     (DB : in out Mock_Type; SQL : String;
      Parameters : Value_List := No_Values;
      Columns : Name_List := No_Names; Affected_Rows : Natural := 0);
   procedure Add_Row (DB : in out Mock_Type; Values : Value_List);
   procedure Verify (DB : Mock_Type);

   type Fault_Point is
     (Open_Call, Prepare_Call, Execute_Call, Next_Call,
      Begin_Call, Commit_Call, Rollback_Call);
   procedure Fail_Next (DB : in out Mock_Type; Point : Fault_Point);

   overriding procedure Open (DB : in out Mock_Type);
   overriding function Is_Open (DB : Mock_Type) return Boolean;
   overriding procedure Close (DB : in out Mock_Type);
   overriding procedure Execute (DB : in out Mock_Type; SQL : String);
   overriding function Prepare
     (DB : in out Mock_Type; SQL : String) return Statement_Type'Class;
   overriding procedure Begin_Transaction (DB : in out Mock_Type);
   overriding procedure Commit (DB : in out Mock_Type);
   overriding procedure Rollback (DB : in out Mock_Type);

   subtype Database_Type is Mock_Type;

private

   -- Internal fixture representation, never part of NATDB.Backend.
   type Value_Kind is
     (Null_Kind, Integer_Kind, Real_Kind, Decimal_Kind, Boolean_Kind,
      Text_Kind, Timestamp_Kind, Binary_Kind);
   Default_Time : constant Timestamp_Type := Ada.Calendar.Time_Of (2000, 1, 1);
   type Value_Type is record
      Kind    : Value_Kind := Null_Kind;
      Integer_Value : Integer_Type := 0;
      Real_Value    : Real_Type := 0.0;
      Decimal_Value : Decimal_Type := 0.0;
      Boolean_Value : Boolean := False;
      Time_Value    : Timestamp_Type := Default_Time;
      Bytes         : Ada.Strings.Unbounded.Unbounded_String;
   end record;

   Null_Value : constant Value_Type := (others => <>);
   No_Values : constant Value_List (1 .. 0) := (others => Null_Value);
   No_Names : constant Name_List (1 .. 0) :=
     (others => Ada.Strings.Unbounded.Null_Unbounded_String);

   package Values_Vectors is new Ada.Containers.Vectors
     (Index_Type => Positive, Element_Type => Value_Type);
   package Names_Vectors is new Ada.Containers.Vectors
     (Index_Type => Positive, Element_Type => Ada.Strings.Unbounded.Unbounded_String,
      "=" => Ada.Strings.Unbounded."=");

   type Expectation is record
      SQL        : Ada.Strings.Unbounded.Unbounded_String;
      Parameters : Values_Vectors.Vector;
      Columns    : Names_Vectors.Vector;
      Results    : Values_Vectors.Vector;
      Row_Count  : Natural := 0;
      Affected   : Natural := 0;
   end record;
   package Expectation_Vectors is new Ada.Containers.Vectors
     (Index_Type => Positive, Element_Type => Expectation);

   type Mock_Type is new Ada.Finalization.Limited_Controlled
     and Connection_Type with record
      Handle : Natural := 0;
      Queue  : Expectation_Vectors.Vector;
   end record;
   overriding procedure Finalize (DB : in out Mock_Type);

   type Binding is record
      Assigned : Boolean := False;
      Item     : Value_Type;
   end record;
   package Bind_Vectors is new Ada.Containers.Vectors
     (Index_Type => Positive, Element_Type => Binding);

   type Statement_State is (Ready, Running, At_Row, Exhausted, Failed, Closed);
   type Mock_Statement is new Ada.Finalization.Limited_Controlled
     and Statement_Type with record
      Handle     : Natural := 0;
      State      : Statement_State := Closed;
      Script     : Expectation;
      Bindings   : Bind_Vectors.Vector;
      Row        : Natural := 0;
      Fulfilled  : Boolean := False;
   end record;

   overriding procedure Execute (Stmt : in out Mock_Statement);
   overriding function Next (Stmt : in out Mock_Statement) return Boolean;
   overriding procedure Reset (Stmt : in out Mock_Statement);
   overriding procedure Close (Stmt : in out Mock_Statement);
   overriding procedure Finalize (Stmt : in out Mock_Statement);

   overriding procedure Set
     (Stmt : in out Mock_Statement; Index : Parameter_Index; Value : Integer_Type);
   overriding procedure Set
     (Stmt : in out Mock_Statement; Index : Parameter_Index; Value : Real_Type);
   overriding procedure Set
     (Stmt : in out Mock_Statement; Index : Parameter_Index; Value : Decimal_Type);
   overriding procedure Set
     (Stmt : in out Mock_Statement; Index : Parameter_Index; Value : Boolean);
   overriding procedure Set
     (Stmt : in out Mock_Statement; Index : Parameter_Index; Value : Text_Type);
   overriding procedure Set
     (Stmt : in out Mock_Statement; Index : Parameter_Index; Value : Timestamp_Type);
   overriding procedure Set
     (Stmt : in out Mock_Statement; Index : Parameter_Index; Value : Binary_Type);
   overriding procedure Set_Null
     (Stmt : in out Mock_Statement; Index : Parameter_Index);

   overriding function Get
     (Stmt : Mock_Statement; Column : Column_Index) return Integer_Type;
   overriding function Get
     (Stmt : Mock_Statement; Column : Column_Index) return Real_Type;
   overriding function Get
     (Stmt : Mock_Statement; Column : Column_Index) return Decimal_Type;
   overriding function Get
     (Stmt : Mock_Statement; Column : Column_Index) return Boolean;
   overriding function Get
     (Stmt : Mock_Statement; Column : Column_Index) return Text_Type;
   overriding function Get
     (Stmt : Mock_Statement; Column : Column_Index) return Timestamp_Type;
   overriding function Get
     (Stmt : Mock_Statement; Column : Column_Index) return Binary_Type;
   overriding function Is_Null
     (Stmt : Mock_Statement; Column : Column_Index) return Boolean;

   overriding function Column_Count (Stmt : Mock_Statement) return Natural;
   overriding function Column_Name
     (Stmt : Mock_Statement; Column : Column_Index) return String;
   overriding function Affected_Rows (Stmt : Mock_Statement) return Natural;

end NATDB.Backend.Mock;
