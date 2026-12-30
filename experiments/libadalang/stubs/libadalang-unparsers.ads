--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2012;

--  Stands in for Libadalang's tables that turn a tree back into source. The IDE changes text, not trees.
with Langkit_Support.Internal;           use Langkit_Support.Internal;
with Langkit_Support.Internal.Unparsing; use Langkit_Support.Internal.Unparsing;

private package Libadalang.Unparsers is

   No_File : aliased constant String := "";

   Unparsers : aliased constant Unparsers_Impl :=
     (Case_Insensitive => True, Default_Config_Filename => No_File'Access, others => <>);

end Libadalang.Unparsers;
