# Reads what we need out of one of Omarchy's PKGBUILDs, so `nix flake update`
# is all it takes to follow a new kernel release: version, hash and patch list
# are never written down a second time here.
#
# This is not a bash parser. It knows `name=value` lines and the source=()
# array with one entry per line, which is how those recipes are written, and
# fails the evaluation when that stops being true.
{ lib }:
dir: # directory with the PKGBUILD, as a string or path
let
  file = "${dir}/PKGBUILD";
  lines = lib.splitString "\n" (builtins.readFile file);

  fail = what: throw "${file}: ${what}. The recipe changed shape, see kernel/pkgbuild.nix.";

  # The value of a plain top-level assignment.
  variable =
    name:
    let
      found = lib.concatMap (
        line:
        let
          m = builtins.match "${name}=([^ $'\"(]+)" line;
        in
        lib.optionals (m != null) m
      ) lines;
    in
    if lib.length found == 1 then lib.head found else fail "expected one plain ${name}= line";

  # The lines between `name=(` and the closing `)`.
  array =
    name:
    let
      start = lib.lists.findFirstIndex (l: l == "${name}=(") null lines;
      rest = lib.drop (start + 1) lines;
      end = lib.lists.findFirstIndex (l: l == ")") null rest;
    in
    if start == null then
      fail "no ${name}=( line"
    else if end == null then
      fail "${name}=( is never closed"
    else
      lib.filter (l: l != "" && !lib.hasPrefix "#" l) (map lib.trim (lib.take end rest));

  # `foo.patch{,.sig}` is the patch and its signature.
  patches = lib.filter (lib.hasSuffix ".patch") (map (lib.removeSuffix "{,.sig}") (array "source"));
  missing = lib.filter (p: !builtins.pathExists "${dir}/${p}") patches;
in
{
  inherit variable;

  # The patches from source=(), in the order prepare() applies them.
  patches =
    if patches == [ ] then
      fail "no patches in source=()"
    else if missing != [ ] then
      fail "these patches aren't next to it: ${toString missing}"
    else
      patches;

  # The first sha256sums entry, which belongs to the kernel tarball.
  firstSha256 =
    let
      found = lib.concatMap (
        line:
        let
          m = builtins.match "sha256sums=\\('([0-9a-f]{64})'" line;
        in
        lib.optionals (m != null) m
      ) lines;
    in
    if lib.length found == 1 then lib.head found else fail "expected one sha256sums=('...' line";
}
