with Ada.Calendar;
with Ada.Streams;

package NATDB.Backend is

   Database_Error   : exception;
   Connection_Error : exception;
   Statement_Error  : exception;

   subtype Integer_Type   is Long_Long_Integer;
   subtype Real_Type      is Long_Long_Float;
   subtype Text_Type      is String;
   subtype Timestamp_Type is Ada.Calendar.Time;
   subtype Binary_Type    is Ada.Streams.Stream_Element_Array;

   type Decimal_Type is delta 0.000_000_01 digits 18;

   subtype Parameter_Index is Positive;
   subtype Column_Index    is Positive;

   type Connection_Type is limited interface;
   type Statement_Type  is limited interface;

   type Connection_Access is access all Connection_Type'Class;
   type Statement_Access  is access all Statement_Type'Class;

   -- Connection

   function Is_Open
     (DB : Connection_Type) return Boolean is abstract;

   procedure Close
     (DB : in out Connection_Type) is abstract;

   procedure Execute
     (DB : in out Connection_Type; SQL : String) is abstract;

   -- Returns a newly allocated statement owned by the caller. Release it
   -- exactly once before the connection is closed or finalized.
   function Prepare
     (DB : in out Connection_Type; SQL : String)
      return Statement_Access is abstract;

   -- Transactions

   procedure Begin_Transaction
     (DB : in out Connection_Type) is abstract;

   procedure Commit
     (DB : in out Connection_Type) is abstract;

   procedure Rollback
     (DB : in out Connection_Type) is abstract;

   -- Statement

   procedure Execute
     (Stmt : in out Statement_Type) is abstract;

   function Next
     (Stmt : in out Statement_Type) return Boolean is abstract;

   procedure Reset
     (Stmt : in out Statement_Type) is abstract;

   procedure Close
     (Stmt : in out Statement_Type) is abstract;

   -- Closes the statement, deallocates it and clears the owning access.
   -- The caller must not keep or use aliases after Release.
   procedure Release
     (Stmt : in out Statement_Access);

   -- Parameters (1-based; bind before Execute)

   procedure Set
     (Stmt : in out Statement_Type; Index : Parameter_Index;
      Value : Integer_Type) is abstract;

   procedure Set
     (Stmt : in out Statement_Type; Index : Parameter_Index;
      Value : Real_Type) is abstract;

   procedure Set
     (Stmt : in out Statement_Type; Index : Parameter_Index;
      Value : Decimal_Type) is abstract;

   procedure Set
     (Stmt : in out Statement_Type; Index : Parameter_Index;
      Value : Boolean) is abstract;

   procedure Set
     (Stmt : in out Statement_Type; Index : Parameter_Index;
      Value : Text_Type) is abstract;

   procedure Set
     (Stmt : in out Statement_Type; Index : Parameter_Index;
      Value : Timestamp_Type) is abstract;

   procedure Set
     (Stmt : in out Statement_Type; Index : Parameter_Index;
      Value : Binary_Type) is abstract;

   procedure Set_Null
     (Stmt : in out Statement_Type; Index : Parameter_Index) is abstract;

   -- Results (1-based; available after Next returns True)

   function Get
     (Stmt : Statement_Type; Column : Column_Index)
      return Integer_Type is abstract;

   function Get
     (Stmt : Statement_Type; Column : Column_Index)
      return Real_Type is abstract;

   function Get
     (Stmt : Statement_Type; Column : Column_Index)
      return Decimal_Type is abstract;

   function Get
     (Stmt : Statement_Type; Column : Column_Index)
      return Boolean is abstract;

   function Get
     (Stmt : Statement_Type; Column : Column_Index)
      return Text_Type is abstract;

   function Get
     (Stmt : Statement_Type; Column : Column_Index)
      return Timestamp_Type is abstract;

   function Get
     (Stmt : Statement_Type; Column : Column_Index)
      return Binary_Type is abstract;

   function Is_Null
     (Stmt : Statement_Type; Column : Column_Index)
      return Boolean is abstract;

   -- Metadata

   function Column_Count
     (Stmt : Statement_Type) return Natural is abstract;

   function Column_Name
     (Stmt : Statement_Type; Column : Column_Index)
      return String is abstract;

   function Affected_Rows
     (Stmt : Statement_Type) return Natural is abstract;

end NATDB.Backend;
