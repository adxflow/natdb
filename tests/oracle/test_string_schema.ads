package Test_String_Schema is
   -- Oracle VARCHAR2 collapses empty text to NULL. CLOB stores both.
   Create_SQL : constant String :=
     "CREATE TABLE natdb_strings (id INTEGER PRIMARY KEY, payload CLOB)";
   Match_SQL : constant String := "DBMS_LOB.COMPARE(payload, TO_CLOB(?)) = 0";
end Test_String_Schema;
