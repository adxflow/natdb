package Test_Type_Schema is
   -- LOBs distinguish empty text / binary values from NULL.
   Create_SQL : constant String :=
     "CREATE TABLE natdb_ada_types ("
     & "id NUMBER(19,0) PRIMARY KEY, i_val NUMBER(19,0), r_val BINARY_DOUBLE, "
     & "t_val CLOB, ts_val TIMESTAMP(9), bin_val BLOB, "
     & "d_val NUMBER(18,8), b_val NUMBER(1,0))";
end Test_Type_Schema;
