package Test_Type_Schema is
   -- SQLite needs TEXT affinity for exact decimals and timestamps.
   -- Future backend directories provide the same fixture with their own DDL.
   Create_SQL : constant String :=
     "CREATE TABLE natdb_ada_types ("
     & "id INTEGER PRIMARY KEY, i_val INTEGER, r_val REAL, t_val TEXT, "
     & "ts_val TEXT, bin_val BLOB, d_val TEXT, b_val INTEGER)";
end Test_Type_Schema;
