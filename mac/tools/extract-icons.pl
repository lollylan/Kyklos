#!/usr/bin/perl
# Liest die Symbole aus src/Icons.cs der Windows-Version und schreibt sie als JSON für die Mac-App.
# So gibt es die Liniensymbole nur an einer Stelle; neue Symbole kommen beim nächsten Bauen automatisch mit.
#   perl tools/extract-icons.pl ../src/Icons.cs > icons.json
use strict;
use warnings;

local $/;
open(my $fh, '<:encoding(UTF-8)', $ARGV[0]) or die "Kann $ARGV[0] nicht lesen: $!";
my $src = <$fh>;
close $fh;
binmode STDOUT, ':encoding(UTF-8)';

sub esc { my $s = shift; $s =~ s/\\/\\\\/g; $s =~ s/"/\\"/g; return $s; }

# Liniensymbole: { "name", "M…" + "M…" },
my ($block) = $src =~ /Dictionary<string, string> Vectors = new Dictionary<string, string>\s*\{(.*?)\n\s*\};/s
    or die "Vectors-Block nicht gefunden";
my @vectors;
while ($block =~ /\{\s*"([^"]+)",\s*((?:"[^"]*"\s*\+?\s*)+)\}/g) {
    my ($name, $parts) = ($1, $2);
    my $data = join('', $parts =~ /"([^"]*)"/g);
    push @vectors, "\"" . esc($name) . "\": \"" . esc($data) . "\"";
}

# Gruppen der Symbolauswahl: Name => [[id, Bezeichnung], …]
my %groups;
while ($src =~ /public static readonly string\[\]\[\] (\w+) =\s*\{(.*?)\n\s*\};/sg) {
    my ($g, $body) = ($1, $2);
    my @items;
    while ($body =~ /new\[\] \{ "([^"]+)", "([^"]+)" \}/g) { push @items, "[\"" . esc($1) . "\", \"" . esc($2) . "\"]"; }
    $groups{$g} = \@items;
}
my ($sections) = $src =~ /Sections =\s*\{(.*?)\};/s or die "Sections nicht gefunden";
my @sec;
while ($sections =~ /KeyValuePair<string, string\[\]\[\]>\("([^"]+)", (\w+)\)/g) {
    my ($title, $g) = ($1, $2);
    next unless $groups{$g};
    push @sec, "{\"title\": \"" . esc($title) . "\", \"icons\": [" . join(', ', @{$groups{$g}}) . "]}";
}

print "{\n\"vectors\": {\n  " . join(",\n  ", @vectors) . "\n},\n\"sections\": [\n  " . join(",\n  ", @sec) . "\n]\n}\n";
