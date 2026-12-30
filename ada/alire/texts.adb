--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2012;

with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Long_Texts;

package body Texts is

   function "&" (Left, Right : String) return String renames Long_Texts."&";

   function Split (S, Separator : String) return Lists.Vector is
      R       : Lists.Vector;
      From, I : Integer := S'First;
   begin
      while I <= S'Last loop
         if Separator /= "" and then Starts (S (I .. S'Last), Separator) then
            if I > From then
               R.Append (S (From .. I - 1));
            end if;
            I := I + Separator'Length;
            From := I;
         else
            I := I + 1;
         end if;
      end loop;
      if From <= S'Last then
         R.Append (S (From .. S'Last));
      end if;
      return R;
   end Split;

   function Replace (S, Old, By : String) return String is
      R : Unbounded_String;
      I : Integer := S'First;
   begin
      while I <= S'Last loop
         if Old /= "" and then Starts (S (I .. S'Last), Old) then
            Append (R, By);
            I := I + Old'Length;
         else
            Append (R, S (I));
            I := I + 1;
         end if;
      end loop;
      return To_String (R);
   end Replace;

   function Mixed (S : String) return String is
      R : String := Lower (S);
   begin
      for I in R'Range loop
         if I = R'First or else R (I - 1) in '_' | '.' then
            R (I) := Ada.Characters.Handling.To_Upper (R (I));
         end if;
      end loop;
      return R;
   end Mixed;

   function Join (L : Lists.Vector; Between : String) return String is
      R : Unbounded_String;
   begin
      for I in L.First_Index .. L.Last_Index loop
         Append (R, (if I = L.First_Index then "" else Between) & L (I));
      end loop;
      return To_String (R);
   end Join;

end Texts;
