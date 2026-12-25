--  SPDX-License-Identifier: AGPL-3.0-or-later
--  What two browsers have to know of each other to connect, taken out of the browser's session description (SDP, RFC
--  8866) and put back into one. Only checked values get in: a link comes from outside.

with JSON;

package Connections is

   Not_Usable : exception;

   --  [name, password, fingerprint, [[address, port, priority, "host" or "srflx"]...]]
   function Essence (Description : String) return JSON.Value;
   function Description (Essence : JSON.Value; Offer : Boolean) return String;

   --  A name as others see it: one line, no invisible or direction-changing characters, 40 characters at most
   function Shown_Name (Name : String) return String;

end Connections;
