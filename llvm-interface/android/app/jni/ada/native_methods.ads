--  SPDX-License-Identifier: Apache-2.0

--  The native methods of the Java class org.example.gnatllvm.jni.Ada

with JNI;
with System;

package Native_Methods is

   function On_Load (VM, Reserved : System.Address) return JNI.Int
   with Export, Convention => C, External_Name => "JNI_OnLoad";
   --  System.loadLibrary calls this

   --  What an app would do

   function Greet
     (E : JNI.Env; Class : JNI.Object; Name : JNI.Object) return JNI.Object
   with Export, Convention => C,
        External_Name => "Java_org_example_gnatllvm_jni_Ada_greet";

   function Sort
     (E : JNI.Env; Class : JNI.Object; Values : JNI.Object) return JNI.Object
   with Export, Convention => C,
        External_Name => "Java_org_example_gnatllvm_jni_Ada_sort";

   function Sum_With_Tasks
     (E : JNI.Env; Class : JNI.Object; Values : JNI.Object) return JNI.Int
   with Export, Convention => C,
        External_Name => "Java_org_example_gnatllvm_jni_Ada_sumWithTasks";

   function Divide_Or_Zero
     (E : JNI.Env; Class : JNI.Object; Left, Right : JNI.Int) return JNI.Int
   with Export, Convention => C,
        External_Name => "Java_org_example_gnatllvm_jni_Ada_divideOrZero";
   --  Handles its Constraint_Error

   function Divide
     (E : JNI.Env; Class : JNI.Object; Left, Right : JNI.Int) return JNI.Int
   with Export, Convention => C,
        External_Name => "Java_org_example_gnatllvm_jni_Ada_divide";
   --  Turns it into a Java exception

   --  For the tests

   function Check
     (E : JNI.Env; Class : JNI.Object; What : JNI.Int) return JNI.Object
   with Export, Convention => C,
        External_Name => "Java_org_example_gnatllvm_jni_Ada_check";
   --  Run a check, and return what happened, "ok" if as it should

   function Thread_Count (E : JNI.Env; Class : JNI.Object) return JNI.Int
   with Export, Convention => C,
        External_Name => "Java_org_example_gnatllvm_jni_Ada_threadCount";
   --  The threads that the Ada runtime knows

   procedure Fail (E : JNI.Env; Class : JNI.Object; How : JNI.Int)
   with Export, Convention => C,
        External_Name => "Java_org_example_gnatllvm_jni_Ada_fail";
   --  End the process with a crash

end Native_Methods;
