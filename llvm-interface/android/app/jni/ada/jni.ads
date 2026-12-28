--  SPDX-License-Identifier: Apache-2.0

--  A small part of the Java Native Interface: strings, arrays of int, and
--  exceptions. More functions can be added in the same way, with their index
--  in JNINativeInterface (the NDK's jni.h, or the JNI specification).

with Ada.Exceptions;
with Interfaces;
with System;

package JNI is

   subtype Object is System.Address;
   --  A reference to a Java object, valid until the native method returns

   subtype Int is Interfaces.Integer_32;
   type Int_Array is array (Natural range <>) of aliased Int
   with Convention => C;

   type Env is private;
   --  The first parameter of each native method, JNIEnv *. The second is the
   --  object, or the class if the method is static. An Env is only valid in
   --  the thread that got it: don't use it in a task.

   Version_1_6 : constant Int := 16#0001_0006#;
   --  For JNI_OnLoad to return

   Pending : exception;
   --  A JNI function failed, and there is a Java exception to throw

   function Value (E : Env; Item : Object) return String;
   function New_String (E : Env; Item : String) return Object;
   --  Java strings, in UTF-8 here. An Item that isn't UTF-8 is taken as
   --  Latin-1, and half a surrogate pair from Java raises Encoding_Error. A
   --  byte order mark at the start is dropped.

   Max_String_Length : constant := 2 ** 16;
   --  Strings longer than this, in bytes for New_String and in characters for
   --  Value, raise Constraint_Error: they are converted on the stack,
   --  which has 1 MB in a Java thread

   function Value (E : Env; Item : Object) return Int_Array;
   function New_Array (E : Env; Item : Int_Array) return Object;
   --  Java arrays int[], copied

   procedure Throw (E : Env; Class, Message : String);
   --  Have the Java method that called throw an exception, once the native
   --  method returns. Class is as in "java/lang/RuntimeException", and Message
   --  as in New_String.

   procedure Throw (E : Env; X : Ada.Exceptions.Exception_Occurrence);
   --  The same, for an Ada exception: the pending Java exception if there is
   --  one, or a RuntimeException.
   --
   --  An Ada exception must not leave a native method: there is no handler to
   --  be found in Java, so that would end the process, or hang the thread on
   --  armeabi-v7a. Hence, each one has
   --  "exception when X : others => JNI.Throw (E, X);".

private

   type Function_Table is array (0 .. 232) of System.Address
   with Convention => C;
   type Function_Table_Access is access constant Function_Table
   with Convention => C;
   type Env is access constant Function_Table_Access
   with Convention => C;

end JNI;
