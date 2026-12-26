--  SPDX-License-Identifier: AGPL-3.0-or-later
with JSON;

package Connections is
   --  What two browsers have to know of each other to connect, taken out of the browser's session description (SDP, RFC
   --  8866; its lines for ICE: RFC 8839) and put back into one. src/session/link.js calls it, through Session:
   --
   --    description of this browser -> Essence -> link or reply code -> Description -> the other browser
   --
   --  The essence is short enough for a link. And only checked values get into the browser: a link comes from outside,
   --  so nothing of it is copied into a description unless it has the expected form.
   --
   --  An essence is [name, password, fingerprint, [[address, port, priority, "host" or "srflx"]...]]:
   --    name, password   the ICE user name fragment and password
   --    fingerprint      SHA-256 of the certificate, as 32 pairs of capital hexadecimal digits with colons between them
   --    address          an IP address, or a name ending in .local behind which the browser hides it
   --    port             an integer
   --    priority         a string of digits, since it can exceed Integer
   --    "host", "srflx"  an address of the device itself, or the one that a STUN server saw
   --  Addresses and people's names can be personal data.

   Not_Usable : exception;
   --  Connection data that is incomplete or impossible, or a name without visible characters

   function Essence (Description : String) return JSON.Value;
   --  The essence of the browser's own description, whose lines end with LF or CR LF. Candidates that are no use here
   --  (TCP, relays, components other than 1) are left out, and so are those after the 16th. Raises Not_Usable if the
   --  name, the password or the SHA-256 fingerprint is missing or malformed, or if no usable address is left.

   function Description (Essence : JSON.Value; Offer : Boolean) return String;
   --  A description with one data channel section, for the browser that did not make the essence. Offer: the essence
   --  is that of the host, who made the offer; else it is that of the guest, who answered. Raises Not_Usable or
   --  JSON.Format_Error if the essence is not of the form above.

   function Shown_Name (Name : String) return String;
   --  A person's name as others see it: one line, without control characters and without the invisible and
   --  direction-changing ones that the body lists. A run of such characters and blanks becomes one blank, or nothing
   --  at either end. It has at most 40 code points; where it is cut off, no blank is left at the end. Name is UTF-8.
   --  Raises Not_Usable if nothing is left.

end Connections;
