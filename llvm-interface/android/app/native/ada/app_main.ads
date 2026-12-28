--  SPDX-License-Identifier: Apache-2.0

with Native_App;

package App_Main is

   procedure Android_Main (App : not null Native_App.App_Access)
   with Export, Convention => C, External_Name => "android_main";
   --  android_native_app_glue calls this in a new thread for each activity,
   --  and the activity ends when it returns. Another one may follow in the
   --  same process, with this library as it was left.

end App_Main;
