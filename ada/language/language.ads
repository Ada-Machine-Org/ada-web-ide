--  SPDX-License-Identifier: AGPL-3.0-or-later

--  Parsing, layout and analysis of Ada text for the page: the main package of the module language. Its calls (package
--  Bridge) come from src/ada/syntax.js, format.js and model.js.
--
--  How a text is read: Tokens makes tokens and comments of it, Syntax finds declarations, statements and blocks in
--  them. From there Layout lays the text out, and Model finds its scopes and symbols. Worlds looks names up across
--  texts. Output packs the results into 32-bit integers.
--
--  The calls below work on the one text that comes as the bytes of the call, in UTF-8. They remember nothing.
--
--    Name      Arguments          Answer                Bytes of the answer
--    keywords  none, no text      [word]                none
--    names     none, no text      [standard, library]   none
--    lex       none               problems              comments and tokens
--    parse     none               problems              the same, then items
--    declare   none               problems              the same, then scopes and symbols
--    format    [width, keep]      string or null        edits
--
--  keywords: the reserved words of Ada in lower case, in alphabetical order.
--  names: two strings with blanks between the names, in lower case: what package Standard declares, and the roots of
--  the libraries that come with a compiler.
--  problems: [[from, to, message, after]], see Tokens.Problem. Those of the lexer have no element after.
--  format: width and keep are the parameters of Layout.Format. The answer is null, without bytes, if the text has a
--  syntax error. Otherwise the bytes hold three integers for each edit: from, to, and the length of what is inserted;
--  the string has all that is inserted, one edit after the other.
--  Bytes are 32-bit integers in the byte order of WebAssembly, low byte first; package Output has their order. All
--  positions and lengths in answers are UTF-16 units from 0 on, as indexes into JavaScript strings are.
--
--  The calls about texts and worlds that stay in the module (unit, world, drop, resolve, name, visible, members,
--  follow, type, lookup, withed) are described in World_Calls.
--
--  Errors: broken Ada is no error, it leads to problems. Constraint_Error for an unknown call; JSON.Format_Error if
--  arguments are missing or of the wrong kind (format looks at them only if the text has no syntax error);
--  Assertion_Error (Ada.Assertions) if the text has more than Tokens.Max_Length bytes.
package Language is
   pragma Elaborate_Body;
end Language;
