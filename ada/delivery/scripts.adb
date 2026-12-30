--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2022;

with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Ada.Strings.Fixed;
with Interfaces;
with Fixes;     use Fixes;
with Long_Texts;
with Manifests; use Manifests;

package body Scripts is

   function "&" (Left, Right : String) return String renames Long_Texts."&";
   function "&" (Left : String; Right : Character) return String renames Long_Texts."&";

   use Ada.Strings;

   --  What the script and the templates install. Alire_Sum is the SHA-256 of the archive that Install_Alire loads.
   GNATprove : constant String := "16.1.0";
   Alire     : constant String := "2.1.0";
   Alire_Sum : constant String := "e3b32cb0afe981b23d1a68da77452cf81ee1d82de8ebaf01c5e233be8b463fbe";

   --  The first two lines of a CI file. Is_Edited looks for them, so another wording would make all stored files
   --  count as edited.
   Mark_1    : constant String := "# Written by the Ada Machine IDE, which updates it when targets, runtime or name change.";
   Mark_2    : constant String := "# Once edited by hand it stays as it is. Checksum: ";

   ------------
   -- Script --
   ------------

   --  The ids of the selected targets, separated by spaces
   function Ids (P : Project) return String is
      T : Text;
   begin
      for B in Boards loop
         if Selected (P) (B) then
            Append (T, (if T = "" then "" else " ") & Id (B));
         end if;
      end loop;
      return To_String (T);
   end Ids;

   --  One shell function for each target, "crates" to fetch Ada Machine, "prove", and a loop over the arguments
   --  that calls them. Each target runs in a subshell, because its function changes the folder.
   --  ada-machine/.fetched is written last, so a fetch that was broken off is repeated.
   function Build_Script (P : Project) return String is
      T   : Text;
      Set : constant Board_Set := Selected (P);
      C   : constant String := "bin/" & Crate (P);
   begin
      Line (T, "#!/bin/sh");
      Line (T, "# Written by the Ada Machine IDE. Once edited by hand it stays as it is.");
      Line (T, "# Builds this project outside the IDE; the CI templates call it too. Needs Linux or macOS, git, Alire 2.1"
               & (if Set (Pico) then " and python3." else "."));
      Line (T, "#   sh ada-machine.sh            build for every target: " & Ids (P));
      Line (T, "#   sh ada-machine.sh <target>   build for this one; images are in boards/<target>/bin");
      Line (T, "#   sh ada-machine.sh prove      run GNATprove for every target; reports are in boards/<target>/obj/gnatprove");
      Line (T, "#   sh ada-machine.sh crates     only fetch the crates of Ada Machine");
      Line (T, "set -eu");
      Line (T, "cd -- ""$(dirname -- ""$0"")/""");              --  "cd -" would lead elsewhere
      Line (T);
      Line (T, "# No Alire index has these crates in a form that can be built, so they come from their repository, in a fixed version.");
      Line (T, "commit=" & Commit);
      Line (T, "fetched=""$commit " & Revision & """");
      Line (T, "crates() {");
      Line (T, "   [ ""$(cat ada-machine/.fetched 2>/dev/null)"" != ""$fetched"" ] || return 0");
      Line (T, "   rm -rf ada-machine");
      Line (T, "   git init -q ada-machine");
      Line (T, "   git -C ada-machine fetch -q --depth 1 " & Repository & " ""$commit""");
      Line (T, "   git -C ada-machine -c advice.detachedHead=false checkout -q FETCH_HEAD");
      Line (T, "   # Without this change no LED blinks on a real Pico.");
      Line (T, "   git -C ada-machine apply <<'PATCH'");
      Append (T, GPIO_Reset);
      Line (T, "PATCH");
      Line (T, "   # Without this one delays on the Uno are 4.75 times too long.");
      Line (T, "   git -C ada-machine apply <<'PATCH'");
      Append (T, Delays);
      Line (T, "PATCH");
      Line (T, "   # Without this one the Uno computes wrong air pressures with the BME280.");
      Line (T, "   git -C ada-machine apply <<'PATCH'");
      Append (T, Pressure);
      Line (T, "PATCH");
      Line (T, "   # The clock that the crate for the ESP32-C3 lacks");
      Line (T, "   git -C ada-machine apply <<'PATCH'");
      Append (T, ESP_Clock);
      Line (T, "PATCH");
      Line (T, "   echo ""$fetched"" > ada-machine/.fetched");
      Line (T, "}");
      for B in Boards loop
         if Set (B) then
            Line (T);
            Line (T, Id (B) & "() {");
            Line (T, "   cd boards/" & Id (B));
            Line (T, "   alr -n build");
            if Has_Image (P, B) then
               case B is
                  when Pico =>
                     Line (T, "   alr -n exec -- arm-eabi-objcopy -O binary " & C & ".elf " & C & ".bin");

                     --  Blocks of 512 bytes with 256 of the image each, for the flash at 16#1000_0000#. The flag
                     --  16#2000# says that the last number of the header names the family of chips, here the RP2040.
                     --  The first two and the one at the end mark the format: https://github.com/microsoft/uf2
                     Line (T, "   # UF2, the format that the Pico's drive takes");
                     Line (T, "   python3 - " & C & ".bin " & C & ".uf2 <<'PYTHON'");
                     Line (T, "import struct, sys");
                     Line (T, "image = open(sys.argv[1], 'rb').read()");
                     Line (T, "count = (len(image) + 255) // 256");
                     Line (T, "with open(sys.argv[2], 'wb') as out:");
                     Line (T, "    for i in range(count):");
                     Line (T, "        out.write(struct.pack('<8I', 0x0A324655, 0x9E5D5157, 0x2000, 0x10000000 + 256 * i, 256, i, count, 0xE48BFF56))");
                     Line (T, "        out.write(image[256 * i:256 * i + 256].ljust(476, b'\0') + struct.pack('<I', 0x0AB16F30))");
                     Line (T, "PYTHON");
                  when Uno =>
                     Line (T, "   alr -n exec -- avr-objcopy -O ihex -j .text -j .data " & C & ".elf " & C & ".hex");
                  when ESP32C3 =>
                     null;
               end case;
               Line (T, "   echo ""boards/" & Id (B) & "/bin/" & Image_Name (P, B) & " is ready""");
            else
               Line (T, "   echo """ & Fact (P, B, "name") & ": sources checked, no image" & """");
            end if;
            Line (T, "}");
         end if;
      end loop;
      Line (T);
      Line (T, "# Fails on errors, not on checks that are not proved. The build before it writes what GNATprove reads about the runtime.");
      Line (T, "prove() {");
      Line (T, "   PATH=$HOME/.alire/bin:$PATH");
      Line (T, "   command -v gnatprove > /dev/null || alr -n install gnatprove=" & GNATprove);
      Line (T, "   cd ""boards/$1""");
      Line (T, "   alr -n build");
      Line (T, "   alr -n gnatprove -j0 --level=1 --output=oneline");
      Line (T, "}");
      Line (T);
      Line (T, "[ $# -gt 0 ] || set -- " & Ids (P));
      Line (T, "for what; do");
      Line (T, "   case $what in");
      Line (T, "      crates) crates ;;");
      for B in Boards loop
         if Set (B) then
            Line (T, "      " & Id (B) & ") crates; (" & Id (B) & ") ;;");
         end if;
      end loop;
      Line (T, "      prove) crates; for target in " & Ids (P) & "; do (prove ""$target""); done ;;");
      Line (T, "      *) echo ""Unknown: $what. One of: " & Ids (P) & " prove crates"" >&2; exit 2 ;;");
      Line (T, "   esac");
      Line (T, "done");
      return To_String (T);
   end Build_Script;

   ---------------
   -- Templates --
   ---------------

   --  Actions are named by commit, which nobody can move to other code as a tag can be. Outside of GitHub they
   --  need the whole address.
   function Checkout (On_GitHub : Boolean) return String is
     (if On_GitHub then "actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7.0.1"
      else "https://github.com/actions/checkout@11d5960a326750d5838078e36cf38b85af677262 # v4.4.0");

   --  Version 4 and later refuse to run outside github.com
   function Upload (On_GitHub : Boolean) return String is
     (if On_GitHub then "actions/upload-artifact@cf430e030ddbb5b0abf93d22962f4752f3646cd9 # v7.0.2"
      else "https://github.com/actions/upload-artifact@c6a3b2bd78b3985e4b2f15397fec357f0fd808de # v3.2.2-node20");

   --  CI files stand at the top of the repository, the project perhaps in a folder of it.
   function Under (P : Project; Path : String) return String is
     (if P.Str ("folder") = "" then Path else P.Str ("folder") & "/" & Path);

   --  What stands for itself in the shell and in YAML
   function Is_Plain (C : Character) return Boolean is (C in 'A' .. 'Z' | 'a' .. 'z' | '0' .. '9' | '.' | '_' | '/' | '-');

   --  The call of the script, to which a target is added. Find_Other reads it back.
   --  Backslashes serve the shell and YAML at once: no " #" or ": " is left, which would end the text for YAML.
   --  Bytes of UTF-8 stay as they are. A folder that begins with "-" gets "./" in front, else sh takes it for options.
   function Run (P : Project) return String is
      T : Text := To_Unbounded_String (if Fixed.Index (P.Str ("folder"), "-") = 1 then "sh ./" else "sh ");
   begin
      for C of Under (P, "ada-machine.sh") loop
         Append (T, (if Is_Plain (C) or else C > ASCII.DEL then "" else "\") & C);
      end loop;
      return To_String (T) & " ";
   end Run;

   --  A path as a value in YAML: between ' if the folder needs that, where a ' is written twice. No shell reads it.
   function Listed (P : Project; Path : String) return String is
      T : Text;
   begin
      if (for all C of P.Str ("folder") => Is_Plain (C)) then
         return Under (P, Path);
      end if;
      for C of Under (P, Path) loop
         Append (T, (if C = ''' then "''" else [1 => C]));
      end loop;
      return "'" & To_String (T) & "'";
   end Listed;

   function Label (P : Project; B : Boards) return String is
     (Fact (P, B, "name") & " (" & Profile (P) & (if Has_Image (P, B) then ")" else ", sources only, no image)"));

   --  The commands that load, check and set up Alire, for Linux on x86-64
   procedure Install_Alire (T : in out Text; Indent : String) is
      Zip : constant String := "alr-" & Alire & "-bin-x86_64-linux.zip";
   begin
      Line (T, Indent & "curl -fsSL --retry 3 -o ""$HOME/alr.zip"" https://github.com/alire-project/alire/releases/download/v" & Alire & "/" & Zip);
      Line (T, Indent & "echo """ & Alire_Sum & "  $HOME/alr.zip"" | sha256sum -c -");
      Line (T, Indent & "unzip -q ""$HOME/alr.zip"" -d ""$HOME/alr""");
      Line (T, Indent & """$HOME/alr/bin/alr"" -n settings --global --set toolchain.assistant false");
   end Install_Alire;

   --  A workflow for GitHub Actions. Forgejo and Gitea take the same format, but other actions and runners.
   function Actions (P : Project; On_GitHub : Boolean) return String is
      T : Text;

      First : Boolean := True;

      --  A job up to the call of the script with Id as its argument
      procedure Job (Id, Title : String; Minutes : String) is
      begin
         if not First then
            Line (T);
         end if;
         First := False;
         Line (T, "  " & Id & ":");
         Line (T, "    name: " & Title);
         Line (T, "    runs-on: " & (if On_GitHub then "ubuntu-24.04" else "docker"));
         if not On_GitHub then
            Line (T, "    container: node:24.24.0-trixie");
         end if;
         Line (T, "    timeout-minutes: " & Minutes);
         Line (T, "    steps:");
         Line (T, "      - uses: " & Checkout (On_GitHub));
         Line (T, "        with:");
         Line (T, "          persist-credentials: false");
         Line (T, "      - name: Install Alire");
         Line (T, "        run: |");
         Install_Alire (T, "          ");
         Line (T, "          echo ""$HOME/alr/bin"" >> ""$GITHUB_PATH""");
         Line (T, "      - run: " & Run (P) & Id);
      end Job;

      --  The step that stores results. The caller adds the member path.
      procedure Keep (Name, Condition : String) is
      begin
         Line (T, "      - uses: " & Upload (On_GitHub));
         if Condition /= "" then
            Line (T, "        if: " & Condition);
         end if;
         Line (T, "        with:");
         Line (T, "          name: " & Name);
         Line (T, "          if-no-files-found: error");
      end Keep;
   begin
      Line (T, "name: Ada Machine");
      Line (T);
      Line (T, "on:");
      Line (T, "  push:");
      Line (T, "  pull_request:");
      Line (T, "  workflow_dispatch:");
      Line (T);
      Line (T, "permissions:");
      Line (T, "  contents: read");
      Line (T);
      Line (T, "jobs:");
      if not On_GitHub then
         Line (T, "  # runs-on is the label of a runner that can start containers. Yours may have another one, for example ubuntu-latest.");
      end if;
      for B in Boards loop
         if Selected (P) (B) then
            Job (Id (B), Label (P, B), "30");
            if Has_Image (P, B) then
               Keep (Crate (P, B), "");
               Line (T, "          path: |");
               Line (T, "            " & Under (P, "boards/") & Id (B) & "/bin/" & Image_Name (P, B));
               Line (T, "            " & Under (P, "boards/") & Id (B) & "/bin/" & Crate (P) & ".elf");
            end if;
         end if;
      end loop;
      Job ("prove", "GNATprove", "60");
      Keep ("gnatprove", "always()");
      Line (T, "          path: " & Listed (P, "boards/*/obj/gnatprove/gnatprove.out"));
      return To_String (T);
   end Actions;

   function GitLab_CI (P : Project) return String is
      T : Text;
   begin
      Line (T, "default:");
      Line (T, "  image: python:3.14.11-trixie");
      Line (T, "  timeout: 60 minutes");
      Line (T, "  before_script:");
      Line (T, "    - |");
      Install_Alire (T, "      ");
      Line (T, "      export PATH=""$HOME/alr/bin:$PATH""");
      for B in Boards loop
         if Selected (P) (B) then
            Line (T);
            Line (T, "# " & Label (P, B));
            Line (T, Id (B) & ":");
            Line (T, "  script: " & Run (P) & Id (B));
            if Has_Image (P, B) then
               Line (T, "  artifacts:");
               Line (T, "    name: " & Crate (P, B));
               Line (T, "    paths:");
               Line (T, "      - " & Listed (P, "boards/" & Id (B) & "/bin/" & Image_Name (P, B)));
               Line (T, "      - " & Listed (P, "boards/" & Id (B) & "/bin/" & Crate (P) & ".elf"));
            end if;
         end if;
      end loop;
      Line (T);
      Line (T, "prove:");
      Line (T, "  script: " & Run (P) & "prove");
      Line (T, "  artifacts:");
      Line (T, "    name: gnatprove");
      Line (T, "    when: always");
      Line (T, "    paths:");
      Line (T, "      - " & Listed (P, "boards/*/obj/gnatprove/gnatprove.out"));
      return To_String (T);
   end GitLab_CI;

   --  FNV-1a, 64 bits, as 16 hexadecimal digits. It finds edits; it is no protection against forgery, and need not be.
   --  CR does not count, nor do blanks and line feeds at the end.
   function Checksum (S : String) return String is
      use Interfaces;
      Digit : constant String := "0123456789abcdef";
      Last  : Natural := S'Last;
      H     : Unsigned_64 := 16#CBF2_9CE4_8422_2325#;
   begin
      while Last >= S'First and then S (Last) in ASCII.LF | ASCII.CR | ' ' loop
         Last := Last - 1;
      end loop;
      for I in S'First .. Last loop
         if S (I) /= ASCII.CR then
            H := (H xor Character'Pos (S (I))) * 16#100_0000_01B3#;
         end if;
      end loop;
      return R : String (1 .. 16) do
         for C of reverse R loop
            C := Digit (Digit'First + Integer (H and 15));
            H := Shift_Right (H, 4);
         end loop;
      end return;
   end Checksum;

   function Template (P : Project; H : Hosters) return String is
      Rest : constant String := (if H = GitLab then GitLab_CI (P) else Actions (P, On_GitHub => H = GitHub));
   begin
      return Mark_1 & ASCII.LF & Mark_2 & Checksum (Rest) & ASCII.LF & Rest;
   end Template;

   function Is_Edited (File : String) return Boolean is
      At_1 : constant Natural := Fixed.Index (File, "" & ASCII.LF);
      At_2 : constant Natural := (if At_1 = 0 then 0 else Fixed.Index (File, "" & ASCII.LF, At_1 + 1));
      Sum  : constant Natural := Fixed.Index (File, Mark_2);
   begin
      --  The checksum has 16 digits, all in the second line, where nothing but the CR of a line end may follow. The
      --  first comparisons make sure that the slices exist.
      return At_2 = 0 or else Sum /= At_1 + 1 or else Sum + Mark_2'Length + 15 > At_2
        or else Fixed.Index (File, Mark_1) /= File'First
        or else File (Sum + Mark_2'Length + 16 .. At_2 - 1) not in "" | [1 => ASCII.CR]
        or else File (Sum + Mark_2'Length .. Sum + Mark_2'Length + 15) /= Checksum (File (At_2 + 1 .. File'Last));
   end Is_Edited;

   --  Looks at every call of a script: ": sh ", then a path that ends in the name of the script, either with
   --  backslashes as Run writes it or between ', see Path_In. The call for P itself ends the search, whatever else was
   --  found.
   procedure Find_Other (File : String; P : Project; Found : out Boolean; Folder : out Text) is
      Script : constant String := "ada-machine.sh";
      Call   : constant String := ": sh ";                  --  see Run
      From   : Natural := Fixed.Index (File, Call);

      --  The path that Word stands for, where Word goes up to the name of the script. Files of earlier versions have it
      --  between ', with nothing in it changed, not even a '. A "./" that Run put in front does not count.
      function Path_In (Word : String) return String is
         T       : Text;
         Escaped : Boolean := False;
      begin
         if Word (Word'First) = ''' then
            return Word (Word'First + 1 .. Word'Last);
         end if;
         for C of Word loop
            Escaped := C = '\' and then not Escaped;
            if not Escaped then
               Append (T, C);
            end if;
         end loop;
         return (if Fixed.Index (To_String (T), "./-") = 1 then Slice (T, 3, Length (T)) else To_String (T));
      end Path_In;
   begin
      Found := False;
      while From > 0 loop
         declare
            First : constant Positive := From + Call'Length;
            Stop  : constant Natural := Fixed.Index (File (First .. File'Last), "" & ASCII.LF);
            Line  : String renames File (First .. (if Stop = 0 then File'Last else Stop - 1));
            Last  : constant Natural := Fixed.Index (Line, Script);
         begin
            if Last > 0 and then (Last = First or else File (Last - 1) in '/' | ''') then
               declare
                  Path : constant String := Path_In (File (First .. Last + Script'Length - 1));
               begin
                  if Path = Under (P, Script) then
                     Found := False;
                     return;
                  elsif not Found then
                     Found := True;
                     Folder := To_Unbounded_String (Path (Path'First .. Path'Last - Script'Length - (if Path = Script then 0 else 1)));
                  end if;
               end;
            end if;
            From := (if First > File'Last then 0 else Fixed.Index (File (First .. File'Last), Call));
         end;
      end loop;
   end Find_Other;

end Scripts;
