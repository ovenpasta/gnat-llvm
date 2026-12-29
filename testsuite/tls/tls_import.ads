package TLS_Import is
   Shared : Integer
     with Import, Convention => C, External_Name => "tls_shared";
   pragma Thread_Local_Storage (Shared);

   function Get return Integer is (Shared) with No_Inline;
end TLS_Import;
