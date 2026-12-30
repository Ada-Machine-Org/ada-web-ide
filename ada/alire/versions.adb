--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2022;

with Ada.Strings.Fixed;
with Long_Texts;
with Texts; use Texts;

package body Versions is

   function "&" (Left, Right : String) return String renames Long_Texts."&";
   function "&" (Left : String; Right : Character) return String renames Long_Texts."&";

   type Part is range 0 .. 10 ** 15;                              --  has room for the 15 digits that are accepted
   type Numbers is array (1 .. 3) of Part;

   function Digit_Only (S : String) return Boolean is (S /= "" and then (for all C of S => C in '0' .. '9'));

   --  A version is Core, "-" and Pre, "+" and build metadata; the last two parts may be missing. The metadata has to go
   --  first, because it may contain "-".
   function Pre_From (S : String) return Natural is (Ada.Strings.Fixed.Index (S, "-"));
   function No_Build (S : String) return String is
      P : constant Natural := Ada.Strings.Fixed.Index (S, "+");
   begin
      return (if P = 0 then S else S (S'First .. P - 1));
   end No_Build;
   function Core (S : String) return String is
      B : constant String := No_Build (S);
      P : constant Natural := Pre_From (B);
   begin
      return (if P = 0 then B else B (B'First .. P - 1));
   end Core;
   function Pre (S : String) return String is
      B : constant String := No_Build (S);
      P : constant Natural := Pre_From (B);
   begin
      return (if P = 0 then "" else B (P + 1 .. B'Last));
   end Pre;

   function Is_Version (S : String) return Boolean is
      L : constant Lists.Vector := Split (Core (S), '.');
   begin
      return L.Last_Index in 1 .. 3 and then (for all P of L => Digit_Only (P) and then P'Length <= 15)
        and then not Starts (S, ".") and then not Ends (Core (S), ".") and then not Contains (S, "..")
        and then (for all C of S => C in '0' .. '9' | 'a' .. 'z' | 'A' .. 'Z' | '.' | '-' | '+');
   end Is_Version;

   function To_Numbers (S : String) return Numbers is
      L : constant Lists.Vector := Split (Core (S), '.');
      R : Numbers := [others => 0];
   begin
      if not Is_Version (S) then
         raise Error with """" & S & """ is not a version";
      end if;
      for I in 1 .. L.Last_Index loop
         R (I) := Part'Value (L (I));
      end loop;
      return R;
   end To_Numbers;

   function Whole (S : String) return String is
      C : constant String := Core (S);
      L : constant Lists.Vector := Split (C, '.');
   begin
      return C & (if L.Last_Index = 1 then ".0.0" elsif L.Last_Index = 2 then ".0" else "")
        & S (S'First + C'Length .. S'Last);
   end Whole;

   --  Section 11 of semver.org: identifiers one by one, numbers by value and before words, words as text; if all are
   --  the same, the shorter list comes first. Numbers with more than 15 digits are compared as text.
   function Pre_Less (Left, Right : String) return Boolean is
      A : constant Lists.Vector := Split (Left, '.');
      B : constant Lists.Vector := Split (Right, '.');
   begin
      if Left = "" or else Right = "" then
         return Left /= "" and then Right = "";                         --  a pre-release comes before its release
      end if;
      for I in 1 .. Integer'Min (A.Last_Index, B.Last_Index) loop
         declare
            X : constant String := A.Element (I);
            Y : constant String := B.Element (I);
         begin
            if X /= Y then
               if Digit_Only (X) and then Digit_Only (Y) and then X'Length <= 15 and then Y'Length <= 15 then
                  if Part'Value (X) /= Part'Value (Y) then
                     return Part'Value (X) < Part'Value (Y);
                  end if;
               elsif Digit_Only (X) /= Digit_Only (Y) then
                  return Digit_Only (X);
               else
                  return X < Y;
               end if;
            end if;
         end;
      end loop;
      return A.Last_Index < B.Last_Index;
   end Pre_Less;

   function Is_Less (L, R : String) return Boolean is
      A : constant Numbers := To_Numbers (L);
      B : constant Numbers := To_Numbers (R);
   begin
      for I in Numbers'Range loop
         if A (I) /= B (I) then
            return A (I) < B (I);
         end if;
      end loop;
      return Pre_Less (Pre (L), Pre (R));
   end Is_Less;

   function Is_Same (L, R : String) return Boolean is
     (To_Numbers (L) = To_Numbers (R) and then not Pre_Less (Pre (L), Pre (R))
       and then not Pre_Less (Left => Pre (R), Right => Pre (L)));

   --  The set is evaluated while it is read, by recursive descent:
   --    Alternatives = Conjunction { "|" Conjunction }      Conjunction = Term { "&" Term }
   --    Term = "!" Term | "(" Alternatives ")" | "*" | "any" | [operator] version
   --  Every part is read even if the result is certain, so a mistake anywhere in Set is found; Is_Set relies on that.
   function Is_In (Version, Set : String) return Boolean is

      --  The signs for "at least" and so on, as ASCII
      S : constant String := Replace (Replace (Replace (Replace (Set,
        Character'Val (16#E2#) & Character'Val (16#89#) & Character'Val (16#A5#), ">="),
        Character'Val (16#E2#) & Character'Val (16#89#) & Character'Val (16#A4#), "<="),
        Character'Val (16#E2#) & Character'Val (16#89#) & Character'Val (16#A0#), "/="),
        Character'Val (16#C2#) & Character'Val (16#AC#), "!");
      I : Positive := S'First;

      procedure Fail with No_Return;
      procedure Fail is
      begin
         raise Error with """" & Set & """ is not a set of versions";
      end Fail;

      procedure Blanks is
      begin
         while I <= S'Last and then S (I) = ' ' loop
            I := I + 1;
         end loop;
      end Blanks;

      function Next_Is (T : String) return Boolean is (Starts (S (I .. S'Last), T));

      function Alternatives (Depth : Natural) return Boolean;

      function Term (Depth : Natural) return Boolean is
         type Operators is (Exactly, Other, At_Least, At_Most, Above, Below, Caret, Tilde);
         Op : Operators := Exactly;
         procedure Take (T : String; As : Operators) is
         begin
            I := I + T'Length;
            Op := As;
         end Take;
      begin
         Blanks;
         if Depth > 50 then
            Fail;
         elsif Next_Is ("!") then
            I := I + 1;
            return not Term (Depth + 1);
         elsif Next_Is ("(") then
            I := I + 1;
            return R : constant Boolean := Alternatives (Depth + 1) do
               if not Next_Is (")") then
                  Fail;
               end if;
               I := I + 1;
               Blanks;
            end return;
         elsif Next_Is ("*") then
            I := I + 1;
            Blanks;
            return True;
         elsif Lower (S (I .. Integer'Min (S'Last, I + 2))) = "any" then
            I := I + 3;
            Blanks;
            return True;
         end if;
         if Next_Is ("/=") then
            Take ("/=", Other);
         elsif Next_Is (">=") then
            Take (">=", At_Least);
         elsif Next_Is ("<=") then
            Take ("<=", At_Most);
         elsif Next_Is (">") then
            Take (">", Above);
         elsif Next_Is ("<") then
            Take ("<", Below);
         elsif Next_Is ("^") then
            Take ("^", Caret);
         elsif Next_Is ("~") then
            Take ("~", Tilde);
         elsif Next_Is ("=") then
            Take ("=", Exactly);
         end if;
         Blanks;
         declare
            From : constant Positive := I;
         begin
            while I <= S'Last and then S (I) in '0' .. '9' | 'a' .. 'z' | 'A' .. 'Z' | '.' | '-' | '+' loop
               I := I + 1;
            end loop;
            declare
               V : String renames S (From .. I - 1);
               A : Numbers;
               B : constant Numbers := To_Numbers (Version);
            begin
               if not Is_Version (V) then
                  Fail;
               end if;
               A := To_Numbers (V);
               Blanks;
               return (case Op is
                  when Exactly  => Is_Same (Version, V),
                  when Other    => not Is_Same (Version, V),
                  when At_Least => not Is_Less (Version, V),
                  when At_Most  => not Is_Less (V, Version),
                  when Above    => Is_Less (V, Version),
                  when Below    => Is_Less (Version, V),
                  when Caret    => not Is_Less (Version, V) and then A (1) = B (1),
                  when Tilde    => not Is_Less (Version, V) and then A (1) = B (1) and then A (2) = B (2));
            end;
         end;
      end Term;

      function Conjunction (Depth : Natural) return Boolean is
         R : Boolean := Term (Depth);
      begin
         while Next_Is ("&") loop
            I := I + 1;
            R := Term (Depth) and R;
         end loop;
         return R;
      end Conjunction;

      function Alternatives (Depth : Natural) return Boolean is
         R : Boolean := Conjunction (Depth);
      begin
         while Next_Is ("|") loop
            I := I + 1;
            R := Conjunction (Depth) or R;
         end loop;
         return R;
      end Alternatives;

   begin
      if Trim (Set) = "" then
         Fail;
      end if;
      return R : constant Boolean := Alternatives (0) do
         if I <= S'Last then
            Fail;
         end if;
      end return;
   end Is_In;

   function Is_Set (Set : String) return Boolean is
   begin
      declare
         Fits : constant Boolean := Is_In ("1.0.0", Set) with Unreferenced;
      begin
         return True;
      end;
   exception
      when Error => return False;
   end Is_Set;

   function Caret (Version : String) return String is ((if To_Numbers (Version) (1) = 0 then "~" else "^")
     & No_Build (Version));

   function Is_Any (Set : String) return Boolean is (Trim (Set) = "*" or else Lower (Trim (Set)) = "any");

end Versions;
