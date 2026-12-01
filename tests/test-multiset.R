# From the repository root: Rscript tests/test-multiset.R
# Evaluate the actual Shinylive source without installing the UI dependencies.
lines <- readLines("index.qmd", warn = FALSE)
first <- grep("^```[{]shinylive-r[}]", lines)[1L]
last <- grep("^```$", lines)
app <- parse(text = lines[seq.int(first + 1L, min(last[last > first]) - 1L)])
lhs_is <- function(expr, lhs) {
  is.call(expr) && identical(expr[[1L]], as.name("<-")) && identical(expr[[2L]], lhs)
}
load_assignments <- function(code, targets, env) {
  for (lhs in targets) {
    hits <- Filter(function(expr) lhs_is(expr, lhs), as.list(code))
    stopifnot(length(hits) == 1L)
    eval(hits[[1L]], env)
  }
}
env <- new.env()
load_assignments(app, lapply(c("VC_VERSION", "compute_inclusive_intersections",
                             "pairwise_fisher", "multiset_pvalue", "multiset_expected",
                             "bh_adjust", "generate_repro_code", "server"), as.name), env)
pvalue <- env$multiset_pvalue

equal <- function(got, expected) {
  stopifnot(length(got) == length(expected), all(is.finite(got)),
            all(abs(got - expected) <= 1e-11 * abs(expected)))
}
fixtures <- list(
  list(N = 10, sets = list(A = setdiff(1:10, 1), B = setdiff(1:10, 2),
                          C = setdiff(1:10, 3)), p = 1),
  list(N = 10, sets = list(A = 1:3, B = c(1, 2, 4)), p = 11/60),
  list(N = 10, sets = list(A = 1:3, B = c(1, 2, 4), C = c(1, 2, 5)), p = 19/1440),
  list(N = 6, sets = list(A = 1:3, B = c(1, 2, 5, 6), C = c(1, 2, 6),
                         D = c(1, 4), E = c(1, 5, 6)), p = NA_real_),
  list(N = 5, sets = list(A = 1:3, B = c(1, 3, 4), C = 1:5, D = 1:5), p = 0.7),
  list(N = 10, sets = list(A = 1:3, B = 4:6, C = 7:9), p = 1)
)
# Independent exhaustive null for small universes, fixing the first draw by symmetry.
enumerate <- function(s, N, k) {
  pools <- lapply(s[-1L], function(n) combn(N, n, simplify = FALSE))
  count <- function(overlap, i) {
    if (length(overlap) < k) return(0)
    if (i > length(pools)) return(1)
    sum(vapply(pools[[i]], function(x) count(intersect(overlap, x), i + 1L), numeric(1)))
  }
  count(seq_len(s[1L]), 1L) / prod(lengths(pools))
}
# Only enable the optional reference when it is present.
check_reference <- requireNamespace("SuperExactTest", quietly = TRUE)
for (fixture in fixtures) {
  sets <- fixture$sets
  N <- fixture$N
  s <- lengths(sets)
  k <- length(Reduce(intersect, sets))
  expected <- enumerate(s, N, k)
  if (!is.na(fixture$p)) equal(expected, fixture$p)
  equal(pvalue(s, k, N), expected)
  equal(pvalue(rev(s), k, N), expected)
  if (check_reference)
    equal(SuperExactTest::MSET(sets, N, lower.tail = FALSE)$p.value, expected)

  # Execute the actual generated R, including its example p-value.
  export <- new.env(parent = globalenv())
  eval(parse(text = env$generate_repro_code(sets, N, "venn", "jaccard")), export)
  equal(export$p_multi, expected)

  # Exercise the real Statistics table and TSV handlers without a browser.
  env$get_sets <- function() sets
  env$get_universe <- function() list(size = N)
  env$req <- stopifnot
  env$reactive <- function(expr) function() expr
  env$renderTable <- function(expr, ...) function() expr
  env$downloadHandler <- function(filename, content) content
  env$output <- new.env()
  load_assignments(as.list(body(env$server))[-1L],
                   list(as.name("multiset_data"), quote(output$multiset_tbl),
                        quote(output$dl_multiset)), env)
  dat <- env$multiset_data()
  eq_p <- vapply(dat$Intersection, function(label) {
    group <- sets[strsplit(label, " ∩ ", fixed = TRUE)[[1L]]]
    kg <- length(Reduce(intersect, group))
    enumerate(lengths(group), N, kg)
  }, numeric(1))
  equal(dat$P, unname(eq_p))
  equal(dat$FDR, p.adjust(dat$P, "BH"))
  equal(dat$P[dat$Degree == length(sets)], expected)
  table <- env$output$multiset_tbl()
  stopifnot(identical(table$P, format.pval(dat$P, digits = 3, eps = 1e-300)))
  tsv <- tempfile(fileext = ".tsv")
  env$output$dl_multiset(tsv)
  saved <- read.delim(tsv, check.names = FALSE)
  equal(saved$P, dat$P)
  equal(saved$FDR, dat$FDR)
  unlink(tsv)
  if (length(sets) == 2L)
    equal(env$pairwise_fisher(sets, N)[1L, 2L], expected)
}

# Rare tail, integer validation, and probability bounds.
equal(pvalue(rep(10, 4), 10, 20000), exp(-3 * lchoose(20000, 10)))
stopifnot(pvalue(c(0, 3, 5), 0, 10) == 1, is.na(pvalue(c(4, 3), 5, 10)),
          is.na(pvalue(c(4, NA), 2, 10)), is.na(pvalue(c(4, 3), 2, 10.5)))
message("Multi-set regression tests passed",
        if (check_reference) paste0(" (SuperExactTest ", packageVersion("SuperExactTest"), ")")
        else " (optional SuperExactTest comparison skipped)")
