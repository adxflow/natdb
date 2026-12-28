package Test_Type_Schema is
   Create_SQL : constant String :=
     "CREATE TABLE natdb_ada_types ("
     & "id INTEGER PRIMARY KEY, i_val BIGINT, r_val DOUBLE PRECISION, "
     & "t_val VARCHAR(2048), ts_val TIMESTAMP, bin_val BLOB, "
     & "d_val DECIMAL(18,8), b_val BOOLEAN)";
end Test_Type_Schema;
