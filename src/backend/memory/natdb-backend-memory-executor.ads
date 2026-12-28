private package NATDB.Backend.Memory.Executor is
   procedure Run (Tables : in out Table_Vectors.Vector; Cmd : Command_Type;
                  Bindings : Value_Vectors.Vector; Results : out Result_Type);
end NATDB.Backend.Memory.Executor;
