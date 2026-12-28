--  GNAT.Sockets on the loopback interface, and name lookup that needs no
--  network

with Ada.Exceptions; use Ada.Exceptions;
with Ada.Streams;    use Ada.Streams;
with GNAT.Sockets;   use GNAT.Sockets;
with Reports;        use Reports;

procedure Socket_Check is

   Loopback : constant Inet_Addr_Type := Inet_Addr ("127.0.0.1");

   procedure Check_Lookup;
   procedure Check_Selector;
   procedure Check_TCP (Address : Inet_Addr_Type; Name : String);
   procedure Check_UDP;

   ------------------
   -- Check_Lookup --
   ------------------

   procedure Check_Lookup is
   begin
      Report ("Image " & Image (Loopback), Image (Loopback) = "127.0.0.1");
      Report ("localhost",
              Addresses (Get_Host_By_Name ("localhost"), 1) = Loopback);

      declare
         Found : constant Address_Info_Array :=
           Get_Address_Info
             ("localhost", "80", Family_Inet, Socket_Stream,
              IP_Protocol_For_TCP_Level);
      begin
         Report ("Get_Address_Info", Found'Length > 0
                 and then Found (Found'First).Addr.Addr = Loopback
                 and then Found (Found'First).Addr.Port = 80);
      end;

      Report ("Get_Service_By_Name",
              Port_Number (Get_Service_By_Name ("http", "tcp")) = 80);
      Info ("Host_Name " & Host_Name);

      begin
         Report ("no such host",
                 Addresses_Length (Get_Host_By_Name ("none.invalid")) = 0);
      exception
         when Host_Error =>
            Report ("Host_Error for no such host", True);
      end;
   end Check_Lookup;

   --------------------
   -- Check_Selector --
   --------------------

   procedure Check_Selector is
      Left, Right : Socket_Type;
      Selector    : Selector_Type;
      R, W        : Socket_Set_Type;
      Status      : Selector_Status;
      Request     : Request_Type (N_Bytes_To_Read);
      Data        : constant Stream_Element_Array := [1, 2, 3];
      Last        : Stream_Element_Offset;

      task Aborter is
         entry Start;
      end Aborter;

      task body Aborter is
      begin
         accept Start;
         delay 0.2;
         Abort_Selector (Selector);
      end Aborter;
   begin
      Create_Selector (Selector);
      Create_Socket_Pair (Left, Right);

      Empty (R);
      Empty (W);
      Set (R, Right);
      Check_Selector (Selector, R, W, Status, 0.1);
      Report ("selector: " & Status'Image, Status = Expired);

      Send_Socket (Left, Data, Last);
      Set (R, Right);
      Check_Selector (Selector, R, W, Status, 5.0);
      Report ("selector: " & Status'Image,
              Status = Completed and then Is_Set (R, Right));
      Control_Socket (Right, Request);
      Report ("bytes to read" & Request.Size'Image, Request.Size = 3);

      Empty (R);
      Aborter.Start;
      Check_Selector (Selector, R, W, Status, 10.0);
      Report ("selector: " & Status'Image, Status = Aborted);

      Close_Socket (Left);
      Close_Socket (Right);
      Close_Selector (Selector);
   end Check_Selector;

   ---------------
   -- Check_TCP --
   ---------------

   procedure Check_TCP (Address : Inet_Addr_Type; Name : String) is

      Server : Socket_Type;
      Bound  : Sock_Addr_Type;

      task Echo is
         entry Start;
      end Echo;
      --  Accepts one connection, reads integers, and sends back their squares,
      --  until it gets zero

      task body Echo is
         Socket : Socket_Type;
         Peer   : Sock_Addr_Type;
         N      : Integer;
      begin
         select
            accept Start;
         or
            terminate;
         end select;

         Accept_Socket (Server, Socket, Peer);
         declare
            Channel : constant Stream_Access := Stream (Socket);
         begin
            loop
               N := Integer'Input (Channel);
               exit when N = 0;
               Integer'Output (Channel, N * N);
            end loop;
         end;
         Close_Socket (Socket);
      exception
         when E : others =>
            Failure (Name & " server", Exception_Information (E));
      end Echo;

      Client : Socket_Type;
      Total  : Integer := 0;
      Item   : Stream_Element_Array (1 .. 4);
      Last   : Stream_Element_Offset;
   begin
      Create_Socket (Server, Address.Family);
      Set_Socket_Option (Server, Socket_Level, (Reuse_Address, True));
      Bind_Socket (Server, Network_Socket_Address (Address, Any_Port));
      Listen_Socket (Server);
      Bound := Get_Socket_Name (Server);
      Echo.Start;

      Create_Socket (Client, Address.Family);
      Connect_Socket (Client, Bound);
      Set_Socket_Option
        (Client, IP_Protocol_For_TCP_Level, (No_Delay, True));

      declare
         Channel : constant Stream_Access := Stream (Client);
      begin
         for J in 1 .. 100 loop
            Integer'Output (Channel, J);
            Total := Total + Integer'Input (Channel);
         end loop;

         Integer'Output (Channel, 0);
      end;

      Report (Name & ": total" & Total'Image, Total = 338350);
      Receive_Socket (Client, Item, Last);
      Report (Name & ": end of connection", Last = Item'First - 1);
      Close_Socket (Client);
      Close_Socket (Server);

      --  Nobody listens there any more

      begin
         Create_Socket (Client, Address.Family);
         Connect_Socket (Client, Bound);
         Report (Name & ": connection to a closed port", False);
      exception
         when E : Socket_Error =>
            Report (Name & ": " & Resolve_Exception (E)'Image,
                    Resolve_Exception (E) = Connection_Refused);
      end;

      Close_Socket (Client);
   end Check_TCP;

   ---------------
   -- Check_UDP --
   ---------------

   procedure Check_UDP is
      A, B : Socket_Type;
      From : Sock_Addr_Type;
      Data : constant Stream_Element_Array := [1, 2, 3, 4, 5];
      Item : Stream_Element_Array (1 .. 10);
      Last : Stream_Element_Offset;
   begin
      Create_Socket (A, Family_Inet, Socket_Datagram);
      Create_Socket (B, Family_Inet, Socket_Datagram);
      Bind_Socket (A, Network_Socket_Address (Loopback, Any_Port));
      Bind_Socket (B, Network_Socket_Address (Loopback, Any_Port));

      Send_Socket (A, Data, Last, Get_Socket_Name (B));
      Receive_Socket (B, Item, Last, From);
      Report ("UDP", Item (1 .. Last) = Data
              and then From = Get_Socket_Name (A));

      Set_Socket_Option (B, Socket_Level, (Receive_Timeout, 0.2));
      begin
         Receive_Socket (B, Item, Last, From);
         Report ("UDP: receive with a timeout", False);
      exception
         when E : Socket_Error =>
            Report ("UDP: " & Resolve_Exception (E)'Image,
                    Resolve_Exception (E) = Resource_Temporarily_Unavailable);
      end;

      Close_Socket (A);
      Close_Socket (B);
   end Check_UDP;

begin
   Check_Lookup;
   Check_TCP (Loopback, "TCP");
   Check_TCP (Loopback_Inet6_Addr, "TCP over IPv6");
   Check_UDP;
   Check_Selector;
   Finish ("socket_check");
exception
   when E : others =>
      Failure ("unexpected exception", Exception_Information (E));
      Finish ("socket_check");
end Socket_Check;
