--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2012;

with Ada.Strings.Unbounded;
use Ada.Strings.Unbounded;
with Fragments;
use Fragments;
with Long_Texts;
with Model;
use Model;
with Names;
use Names;
with Refactorings;
with Tokens;
use Tokens;
with Unicode_Text;
with Units;
use Units;
with Worlds;
use Worlds;

package body Quick_Fixes is

   function "&" (Left, Right : String) return String renames Long_Texts."&";

   --  Could the undeclared name at token K be that of a procedure?
   function Is_Call (U : Unit_Access; K : Integer) return Boolean is
     (K >= 0
        and then V (U, Name_Start (U, K) - 1) in Semicolon | K_Then | K_Else | K_Loop | K_Begin | Arrow
        and then V (U, K + 1) in Open_Paren | Semicolon);

   procedure Find_Offers (A : Analysis; Doc, Index : Natural; List : in out Offer_Lists.List) is
      U : constant Unit_Access := A.Docs.Data (Doc).U;
      X : Projects.Problem renames A.Problems.Data (Doc).List.Data (Index);

      procedure Add (Kind : Kinds; Title : String; Text : String := "") is
      begin
         Offer_Lists.Append (List, (Kind, To_Unbounded_String (Title), To_Unbounded_String (Text)));
      end Add;
   begin
      case X.Code is
         when Missing_With =>
            Add (Add_With, "Add ""with " & Image (X.Name) & ";""", Image (X.Name));
         when Unused_With =>
            Add (Remove_With, "Remove ""with " & Image (X.Name) & ";""", Image (X.Name));
         when No_Param | Undefined | No_Member =>
            declare
               Near : constant String := Suggestion (A, Doc, X);
               K    : constant Integer := Token_From (U, X.From);
            begin
               if Near /= "" then
                  Add (Change_Name, "Change to """ & Near & """", Near);
               end if;
               if X.Code /= No_Param
                    and then Is_Call (U, K)
                    and then (X.Code = Undefined
                                or else (Is_Symbol (X.Owner) and then Doc_Of (A, X.Owner.U) >= 0))
               then
                  Add
                    (Add_Procedure,
                     "Create procedure """
                     & Units.Image (U, K)
                     & """"
                     & (if Is_Symbol (X.Owner) then " in " & Fragments.Image (X.Owner) else ""));
               end if;
            end;
         when No_Body =>
            if Sym (X.Sym).Kind /= Protected_Symbol then
               Add (Add_Body, "Create the body of """ & Fragments.Image (X.Sym) & """");
            end if;
         when Unused =>
            --  Not one of several names in one declaration
            if Sym (X.Sym).Kind /= Type_Symbol
                 and then Sym (X.Sym).Item /= Model.None
                 and then V (U, Item_Of (X.Sym).A + 1) /= Comma
            then
               Add (Remove_Declaration, "Remove """ & Fragments.Image (X.Sym) & """");
            end if;
         when others =>
            null;
      end case;
   end Find_Offers;

   procedure Fix (P : in out Plan; Doc : Natural; X : Projects.Problem; O : Offer) is
      U               : constant Unit_Access := P.Base.Docs.Data (Doc).U;
      Name_List, None : Name_Lists.List;
      K               : constant Integer := Token_From (U, X.From);
   begin
      case O.Kind is
         when Add_Procedure =>
            Refactorings.Create_Subprogram (P, Doc, X);
            return;
         when Add_Body =>
            Refactorings.Create_Body (P, Doc, Only => Sym (X.Sym).Lower);
            return;
         when Add_With =>
            Name_Lists.Append (Name_List, Name_Of (To_String (O.Text)));
            Refactorings.Edit_Withs (P.Edits, U, Doc, New_Names => Name_List, Old => None);
         when Remove_With =>
            Name_Lists.Append (Name_List, Name_Of (Unicode_Text.Lower (To_String (O.Text))));
            Refactorings.Edit_Withs (P.Edits, U, Doc, New_Names => None, Old => Name_List);
         when Change_Name =>
            Plans.Add (P, Doc, Tok (U, K).From, Tok (U, X.Tok).To, To_String (O.Text));
         when Remove_Declaration =>
            --  X may come from another copy of the text, so only its numbers count.
            Plans.Add
              (P,
               Doc,
               Start_Of (U, Item_Of ((U, X.Sym.S))),
               Behind_Line (U, End_Of (U, Item_Of ((U, X.Sym.S)))),
               "");
      end case;
      Name_Lists.Free (Name_List);
      P.Title := O.Title;
      P.Focus := P.Base.Docs.Data (Doc).Id;
      P.Position := X.From;
      Verify (P);
   end Fix;

end Quick_Fixes;
