package Test_Type_Schema is
   -- DECIMAL is native and exact. MySQL DATETIME/TIMESTAMP are limited
   -- to microseconds, so text preserves the entire Ada.Calendar.Time value.
   Create_SQL : constant String :=
     "CREATE TABLE natdb_ada_types ("
     & "id BIGINT PRIMARY KEY, i_val BIGINT, r_val DOUBLE, t_val TEXT, "
     & "ts_val VARCHAR(40) CHARACTER SET ascii, bin_val LONGBLOB, "
     & "d_val DECIMAL(18,8), b_val BOOLEAN) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4";
end Test_Type_Schema;
