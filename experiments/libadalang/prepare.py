#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
"""Copies of the few sources that need a change for the browser, into $LAL/patched. Everything else is compiled as released.

What goes: project files (GNATCOLL.Projects, GPR2) and the unparser (Prettier_Ada, VSS), which only Libadalang's own rewriting uses.
"""
import os, re
LAL = os.environ['LAL']; GEN = os.environ.get('LAL_SOURCE', LAL + '/src/libadalang') + '/src/'; LKT = LAL + '/src/langkit/langkit/support/'
os.makedirs(LAL + '/patched', exist_ok=True)


def patch(path, *changes):
    text = open(path, encoding='utf-8').read()
    for pattern, new, count in changes:
        text, n = re.subn(pattern, lambda m: new, text, flags=re.M | re.S)
        if n != count: raise SystemExit(f'{path}: {pattern!r} found {n} times, not {count}')
    new = f'{LAL}/patched/{os.path.basename(path)}'
    if not os.path.exists(new) or open(new, encoding='utf-8').read() != text:       # unchanged files keep their time
        with open(new, 'w', encoding='utf-8') as f: f.write(text)


patch(GEN + 'libadalang-analysis.ads', (r'^ *with (GNATCOLL\.Projects|GPR2\.[\w.]+);\n', '', 3), (r'^function Create_Context_From_Project\n.*?(?=^function Create_Context_From_Project|^procedure Set_Target)', '', 2))
patch(GEN + 'libadalang-analysis.adb', (r'^ *with Libadalang\.(GPR_Impl|Project_Provider);\n', '', 2), (r'^-+\n-- Create_Context_From_Project --\n-+\n.*?^end Create_Context_From_Project;\n', '', 2))
patch(GEN + 'libadalang-unit_files.adb', (r'^with (GNAT\.Task_Lock|GNATCOLL\.Projects|GNATCOLL\.VFS; use GNATCOLL\.VFS|Libadalang\.Project_Provider);\n', '', 4),
      (r'^   function Default_Provider return.*?^   end Default_Provider;\n', '   function Default_Provider return LAL.Unit_Provider_Reference is (LAL.No_Unit_Provider_Reference);\n', 1),
      (r'^   function File_From_Unit.*?^   end File_From_Unit;\n', '''   function File_From_Unit (Name : Text_Type; Kind : Analysis_Unit_Kind) return String is
      Result : String := Unit_String_Name (Name);
   begin
      for C of Result loop
         if C = '.' then
            C := '-';
         end if;
      end loop;
      return Result & (if Kind = Unit_Specification then ".ads" else ".adb");
   end File_From_Unit;
''', 1))
patch(LKT + 'langkit_support-internal-unparsing.ads', (r'^with Prettier_Ada\.Documents;\n', '', 1), (r'Prettier_Ada\.Documents\.Format_Options_Type', 'Boolean', 1))
patch(os.environ['GNAT_SRC'] + '/g-expect.adb', (r'Target_OS = Windows', 'False', 1),
      (r'^   procedure Dup2 \(Old_Fd, New_Fd : File_Descriptor\);\n   pragma Import \(C, Dup2(, "\w+")?\);\n', '   procedure Dup2 (Old_Fd, New_Fd : File_Descriptor) is null;\n', 1))
patch(LKT + 'langkit_support-internal-conversions.ads', (r'^with Langkit_Support\.Generic_API\.Rewriting;\nuse Langkit_Support\.Generic_API\.Rewriting;\n', '', 1),
      (r'^   --  Converters for rewriting handles.*?(?=^end )', '', 1))
# The same symbol as an address here and as an access value in the spec: valid Ada, but LLVM's verifier refuses the unit.
patch(GEN + 'libadalang-generic_api.adb', (r'Desc_Address : constant System\.Address := Desc\'Address', "Desc_Pointer : constant Langkit_Support.Internal.Descriptor.Language_Descriptor_Access := Desc'Access", 1),
      (r'^with Langkit_Support\.Internal\.Conversions;\n', 'with Langkit_Support.Internal.Conversions;\nwith Langkit_Support.Internal.Descriptor;\n', 1))
# GNAT-LLVM places a variant's components at the next multiple of 8 when they are used, but leaves out that gap when it computes the size of a constrained
# subtype, by which nodes are allocated. So nodes overlapped where pointers have 4 bytes. With this component there is no gap.
patch(GEN + 'libadalang-implementation.ads', (r'^      Last_Attempted_Child : Integer;\n', '      Last_Attempted_Child : Integer;\n      No_Gap : Integer := 0;\n', 1))
# The procedure called later as (Address) is one with an "in out" access value, which is passed and handed back by copy. Machine code gets away with that,
# WebAssembly checks the signature of every indirect call and stops.
patch(GEN + 'libadalang-implementation.adb', (r'^      function Convert is new Ada\.Unchecked_Conversion\n        \(System\.Address, Destroy_Procedure\);\n      procedure Destroy_Procedure \(Object : in out T_Access\) renames Destroy;\n',
      '''      function Convert is new Ada.Unchecked_Conversion
        (System.Address, Destroy_Procedure);
      function To_Object is new Ada.Unchecked_Conversion
        (System.Address, T_Access);
      procedure Destroy_Procedure (Object : System.Address) is
         It : T_Access := To_Object (Object);
      begin
         Destroy (It);
      end Destroy_Procedure;
''', 1))
