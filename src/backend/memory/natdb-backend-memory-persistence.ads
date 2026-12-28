private package NATDB.Backend.Memory.Persistence is
   -- Resolve the path before reserving it in the connection-state map.
   function Path (Filename : String) return String;

   -- Missing database => empty tables and Exists = False. If publication
   -- of a previous save was interrupted, recover its validated backup.
   procedure Load
     (Filename : String;
      Tables   : out Table_Vectors.Vector;
      Exists   : out Boolean);

   -- Save a complete snapshot; never truncate the last valid database.
   -- File I/O is performed outside protected actions.
   procedure Save (Filename : String; Tables : Table_Vectors.Vector);
end NATDB.Backend.Memory.Persistence;
