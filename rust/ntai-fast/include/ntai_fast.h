#ifndef NTAI_FAST_H
#define NTAI_FAST_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct NtaiBuf {
    uint8_t *ptr;
    size_t len;
} NtaiBuf;

/* Returns the C-ABI version implemented by this shared library (currently 1). */
uint32_t ntai_abi_version(void);

/* Releases a buffer returned by any ntai_* function. Safe to call with ptr == NULL. */
void ntai_free_buf(NtaiBuf buf);

/* Returns 1 if UTF-8 input contains disallowed control/bidi/invisible format chars
 * (Unicode Cc/Cf excluding \t, \r, \n), 0 if clean, -1 on invalid pointer/UTF-8. */
int32_t ntai_has_disallowed_chars(const uint8_t *ptr, size_t len);

/* Classifies a parsed command (name + encoded argument tokens) using the full safety gate rules.
 * tokens_ptr uses '\x1e' to separate tokens and '\x1f' to separate fields:
 *   kind \x1f text \x1f flag \x1f arg
 * Returns empty buffer (len == 0) when safe, or UTF-8 risk reason string when flagged. */
NtaiBuf ntai_classify_named_command(
    const uint8_t *name_ptr, size_t name_len,
    const uint8_t *tokens_ptr, size_t tokens_len,
    uint8_t piped,
    uint32_t depth);

/* Standalone PowerShell command lexer/DFA/AST safety classifier.
 * Returns '\n'-separated unique risk reasons (empty buffer when safe). */
NtaiBuf ntai_classify_command(const uint8_t *cmd_ptr, size_t cmd_len);

/* Batch standalone classifier for '\0'-separated PowerShell commands.
 * Returns '\0'-separated risk summaries (each summary is '\n'-separated reasons). */
NtaiBuf ntai_classify_command_batch(const uint8_t *batch_ptr, size_t batch_len);

/* Redacts API keys, tokens, JWTs, PEM keys, auth headers, URL creds, and secret flags. */
NtaiBuf ntai_redact_secrets(const uint8_t *text_ptr, size_t text_len);

/* Batch-redacts '\0'-separated UTF-8 texts in a single FFI call. */
NtaiBuf ntai_redact_batch(const uint8_t *batch_ptr, size_t batch_len);

/* Cleans LLM command replies (extracts first fenced block, strips prose / inline backticks). */
NtaiBuf ntai_clean_command(const uint8_t *resp_ptr, size_t resp_len);

/* Classifies natural-language intent.
 * Returns UTF-8 string "category|is_model_query|score_milli|matched_keywords". */
NtaiBuf ntai_detect_intent(const uint8_t *query_ptr, size_t query_len);

/* Batch-classifies '\0'-separated natural-language queries in one FFI call. */
NtaiBuf ntai_detect_intent_batch(const uint8_t *batch_ptr, size_t batch_len);

/* Scores '\0'-separated history records ("request\x1fcommand\x1fpath_type") against a query.
 * Writes one double score per entry into out_scores (capacity >= entry count).
 * Returns number of entries scored, or -1 on error. */
int64_t ntai_score_history_batch(
    const uint8_t *query_ptr, size_t query_len,
    const uint8_t *current_path_type_ptr, size_t current_path_type_len,
    const uint8_t *entries_ptr, size_t entries_len,
    double *out_scores,
    size_t out_capacity);

#ifdef __cplusplus
}
#endif

#endif /* NTAI_FAST_H */
