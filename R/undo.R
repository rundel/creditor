#' Undo and redo
#'
#' @description
#' An undo manager tracks the local changes made to a document after it
#' is created, and can undo and redo them. Changes imported from other
#' replicas are never undone: an undo reverses only this replica's own
#' edits, adjusted for whatever others have done since.
#'
#' * `doc_undo_manager()` creates an undo manager for `doc`.
#' * `undo()` and `redo()` step backward and forward. If there is no
#'   step to take they do nothing, or with `strict = TRUE` raise an
#'   error. A step whose changes have all since been overwritten by
#'   other replicas would change nothing, so it is skipped and the
#'   next step is taken in the same call.
#' * `can_undo()` and `can_redo()` report whether a step is available.
#'   A step that would be skipped still counts, so `can_undo()` can be
#'   `TRUE` when `undo()` would change nothing.
#' * `undo_count()` and `redo_count()` return the number of steps
#'   available.
#' * `undo_group()` evaluates `code` and records all the changes it
#'   makes as a single undo step. Pending edits are committed when the
#'   group starts and when it ends, so the step contains exactly the
#'   edits made by `code`. Groups cannot be nested. If changes to the
#'   same container are imported from another replica while the group
#'   is open, Loro closes the step early and the group is recorded as
#'   more than one step. With `strict = TRUE` it is an error for `code`
#'   to make no edits.
#' * `undo_pause()` stops recording local edits as undo steps until
#'   `undo_resume()`; `undo_is_paused()` reports the state. Edits made
#'   while paused cannot be undone.
#' * `undo_clear()` discards all undo and redo steps.
#'
#' Checking out another version with [`doc_checkout()`] clears the undo
#' and redo history.
#'
#' Undoing the deletion of a child container brings back its contents
#' in a new container with a new id. Handles to the old container
#' remain deleted (see [`container_is_deleted()`]), so fetch the
#' container again from its parent after an undo.
#'
#' Each commit is one undo step, so call [`doc_commit()`] between edits
#' that should be undone separately. Commits closer together than
#' `merge_interval` are combined into one step.
#'
#' @param doc A [`loro_doc`].
#' @param merge_interval Commits made within this many seconds of
#'   the previous one join its undo step. The default, `0`, keeps every
#'   commit separate.
#' @param max_steps Maximum number of undo steps to keep.
#' @param exclude_origins A character vector of origin prefixes. Commits
#'   whose `origin` (see [`doc_commit()`]) starts with one of them are
#'   not recorded as undo steps.
#' @param manager An undo manager from `doc_undo_manager()`.
#' @param code Code that edits the document.
#' @param strict Whether doing nothing is an error: for `undo()` and
#'   `redo()`, having no step to take, and for `undo_group()`, `code`
#'   making no edits.
#'
#' @return `doc_undo_manager()` returns an undo manager. `undo()`,
#'   `redo()`, `undo_group()`, `undo_pause()`, `undo_resume()`, and
#'   `undo_clear()` return `manager` invisibly. `can_undo()`,
#'   `can_redo()`, and `undo_is_paused()` return a logical, and
#'   `undo_count()` and `redo_count()` an integer.
#'
#' @examples
#' doc = loro_doc()
#' text = doc_text(doc)
#' manager = doc_undo_manager(doc)
#'
#' text_insert(text, 1, "Hello")
#' doc_commit(doc)
#' text_insert(text, 6, " world")
#' doc_commit(doc)
#'
#' undo(manager)
#' text_get(text)
#' redo(manager)
#' text_get(text)
#'
#' @name undo
NULL

loro_undo_manager = S7::new_class(
  "loro_undo_manager",
  package = "creditor",
  properties = list(ptr = S7::class_any, doc = S7::class_any)
)

check_manager = function(manager, call = rlang::caller_env()) {
  if (!S7::S7_inherits(manager, loro_undo_manager)) {
    cli::cli_abort(
      "{.arg manager} must be a {.cls loro_undo_manager}, not {.obj_type_friendly {manager}}.",
      call = call
    )
  }
  invisible(manager)
}

#' @rdname undo
#' @export
doc_undo_manager = function(
  doc,
  merge_interval = 0,
  max_steps = 100,
  exclude_origins = character()
) {
  check_doc(doc)
  merge_interval = check_seconds(merge_interval, "merge_interval", 0)
  max_steps = check_count(max_steps, "max_steps", 1)
  if (!is.character(exclude_origins) || anyNA(exclude_origins) || any(exclude_origins == "")) {
    cli::cli_abort("{.arg exclude_origins} must be a character vector of non-empty strings.")
  }
  loro_undo_manager(
    doc = doc@ptr,
    ptr = loro_undo_new_impl(
      doc@ptr,
      merge_interval,
      max_steps,
      as_utf8(exclude_origins, "exclude_origins")
    )
  )
}

#' @rdname undo
#' @export
undo_count = function(manager) {
  check_manager(manager)
  loro_undo_counts_impl(manager@ptr)[1]
}

#' @rdname undo
#' @export
redo_count = function(manager) {
  check_manager(manager)
  loro_undo_counts_impl(manager@ptr)[2]
}

#' @rdname undo
#' @export
undo_pause = function(manager) {
  check_manager(manager)
  loro_undo_pause_impl(manager@ptr, TRUE)
  invisible(manager)
}

#' @rdname undo
#' @export
undo_resume = function(manager) {
  check_manager(manager)
  loro_undo_pause_impl(manager@ptr, FALSE)
  invisible(manager)
}

#' @rdname undo
#' @export
undo_is_paused = function(manager) {
  check_manager(manager)
  loro_undo_is_paused_impl(manager@ptr)
}

#' @rdname undo
#' @export
undo_clear = function(manager) {
  check_manager(manager)
  loro_undo_clear_impl(manager@ptr)
  invisible(manager)
}

#' @rdname undo
#' @export
undo = function(manager, strict = FALSE) {
  check_manager(manager)
  check_bool(strict, "strict")
  on.exit(deliver_events(), add = TRUE)
  if (!loro_undo_undo_impl(manager@ptr) && strict) {
    cli::cli_abort("There is nothing to undo.")
  }
  invisible(manager)
}

#' @rdname undo
#' @export
redo = function(manager, strict = FALSE) {
  check_manager(manager)
  check_bool(strict, "strict")
  on.exit(deliver_events(), add = TRUE)
  if (!loro_undo_redo_impl(manager@ptr) && strict) {
    cli::cli_abort("There is nothing to redo.")
  }
  invisible(manager)
}

#' @rdname undo
#' @export
can_undo = function(manager) {
  check_manager(manager)
  loro_undo_counts_impl(manager@ptr)[1] > 0L
}

#' @rdname undo
#' @export
can_redo = function(manager) {
  check_manager(manager)
  loro_undo_counts_impl(manager@ptr)[2] > 0L
}

#' @rdname undo
#' @export
undo_group = function(manager, code, strict = FALSE) {
  check_manager(manager)
  check_bool(strict, "strict")
  loro_doc_commit_impl(manager@doc, NULL, NULL, NULL)
  before = loro_doc_frontiers_impl(manager@doc)
  tryCatch(
    loro_undo_group_impl(manager@ptr, TRUE),
    error = function(cnd) {
      if (!grepl("already an active undo group", conditionMessage(cnd), fixed = TRUE)) {
        stop(cnd)
      }
      cli::cli_abort("Undo groups cannot be nested.", call = NULL)
    }
  )
  open = TRUE
  close = function() {
    if (open) {
      open <<- FALSE
      loro_doc_commit_impl(manager@doc, NULL, NULL, NULL)
      loro_undo_group_impl(manager@ptr, FALSE)
      deliver_events()
    }
  }
  on.exit(close())
  force(code)
  close()
  if (strict && identical(loro_doc_frontiers_impl(manager@doc), before)) {
    cli::cli_abort("{.arg code} made no edits.")
  }
  invisible(manager)
}

S7::method(print, loro_undo_manager) = function(x, ...) {
  counts = loro_undo_counts_impl(x@ptr)
  cli::cli_text("{.cls loro_undo_manager} {counts[1]} undo, {counts[2]} redo")
  invisible(x)
}
