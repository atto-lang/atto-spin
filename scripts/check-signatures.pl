#!/usr/bin/env perl
# Spin source convention. The compiler separately checks types and loan lifetimes.
use strict;
use warnings;

sub violations {
    my ($source) = @_;
    # Preserve positions and line numbers while ignoring literals and comments.
    $source =~ s{"(?:\\.|[^"\\])*"|//[^\n]*|/\*.*?\*/}{$& =~ s/[^\n]/ /gr}gse;
    my @errors;
    my @groups;
    while ($source =~ /(\w+!+|\w+|->|\S)/g) {
        my ($token, $offset) = ($1, $-[0]);
        if ($token eq '(') {
            push @groups, { start => $offset, ops => [] };
        } elsif ($token eq ')' && @groups) {
            my $group = pop @groups;
            next unless @{$group->{ops}};
            # Includes interface methods, expression bodies and constructors.
            my $prefix = substr($source, 0, $group->{start});
            my $signature = $source =~ /\G(?=\s*(?:->|:|\{))/gc
                && $prefix !~ /(?:[.?]|\breturn)\s*\w+\s*$/;
            for my $item (@{$group->{ops}}) {
                my ($op, $offset) = @$item;
                my $parameter_only = $op eq 'mut' || $op eq 'rebind';
                next if $signature && $parameter_only;
                next if !$signature && !$parameter_only;
                my $where = $signature ? "parameter" : "argument";
                my $line = 1 + (substr($source, 0, $offset) =~ tr/\n//);
                push @errors, "line $line: $op in $where list";
            }
        } elsif (@groups && $token =~ /^(?:(?:borrow|share|take|copy)!+|mut|rebind)$/) {
            next unless $source =~ /\G(?=\s+\w)/gc;
            push @{$groups[-1]{ops}}, [$token, $offset];
        }
    }
    return @errors;
}

for my $op (qw(borrow! take! share! copy!)) {
    for my $signature ("fnc f(int i,\n $op T t): T -> t;", "handle($op T t) -> void;",
                       "pub constructor($op T t) {}") {
        die "missed $signature" unless violations($signature);
    }
    die "flagged valid argument" if violations(qq{fnc f(rebind mut T x): T -> g($op x);});
}
die "wrong diagnostic" unless (violations("fnc f(\n take! T t): T -> t;"))[0] eq "line 2: take! in parameter list";
die "missed mut argument" unless violations("app.dispatch(mut request);");
die "flagged ternary" if violations("ok ? read(borrow! x) : other;");
die "flagged comment or literal" if violations(q{fnc f(/* take! */ T t): String -> "g(copy! T x):";});

open my $files, '-|', 'git', 'ls-files', '-z', '--', '*.atto' or die $!;
my @paths = split /\0/, do { local $/; <$files> };
close $files or die "git ls-files failed";
die "no Atto sources" unless @paths;
my $failures = 0;
for my $path (@paths) {
    open my $file, '<', $path or die "$path: $!";
    my $source = do { local $/; <$file> };
    for my $error (violations($source)) {
        warn "$path: $error\n";
        $failures++;
    }
}
exit 1 if $failures;
print "Checked signatures in ", scalar(@paths), " Atto files\n";
