#include "natdb_oracle_sql.h"
#include <ctype.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static int identifier(unsigned char c)
{
    return isalnum(c) || c == '_' || c == '$' || c == '#' || c >= 128;
}

char *natdb_oracle_sql(const char *sql, size_t length, size_t *parameters,
                      char error[512])
{
    size_t i = 0, out = 0, count = 0;
    char *result = NULL;
    const char *why = "invalid Oracle SQL";
    *parameters = 0;
    if (!sql || !length || memchr(sql, 0, length)) goto failed;
    /* Reserve extra bytes only for potential markers (including quoted ones). */
    size_t markers = 0;
    for (size_t j = 0; j < length; ++j) if (sql[j] == '?') ++markers;
    if (length == SIZE_MAX || markers > (SIZE_MAX - length - 1) / 29) {
        why = "SQL too large";
        goto failed;
    }
    result = malloc(length + markers * 29 + 1);
    if (!result) { why = "out of memory"; goto failed; }
    while (i < length) {
        size_t start = i;
        char c = sql[i];
        if (c == '-' && i + 1 < length && sql[i + 1] == '-') {
            i += 2;
            while (i < length && sql[i] != '\n' && sql[i] != '\r') ++i;
        } else if (c == '/' && i + 1 < length && sql[i + 1] == '*') {
            i += 2;
            while (i + 1 < length && !(sql[i] == '*' && sql[i+1] == '/')) ++i;
            if (i + 1 >= length) { why = "unterminated SQL comment"; goto failed; }
            i += 2;
        } else if ((c == 'q' || c == 'Q') && i + 2 < length &&
                   sql[i+1] == '\'' &&
                   (!i || !identifier((unsigned char)sql[i-1]) ||
                    ((sql[i-1]=='n' || sql[i-1]=='N') &&
                     (i==1 || !identifier((unsigned char)sql[i-2]))))) {
            char end = sql[i+2];
            if (end == '[') end = ']';
            else if (end == '(') end = ')';
            else if (end == '{') end = '}';
            else if (end == '<') end = '>';
            i += 3;
            while (i+1 < length && !(sql[i]==end && sql[i+1]=='\'')) ++i;
            if (i+1 >= length) { why = "unterminated Oracle q-quote"; goto failed; }
            i += 2;
        } else if (c == '\'' || c == '"') {
            ++i;
            for (;;) {
                if (i >= length) { why = "unterminated SQL quote"; goto failed; }
                if (sql[i++] == c) {
                    if (i < length && sql[i] == c) { ++i; continue; }
                    break;
                }
            }
        } else if (c == '?') {
            int n = snprintf(result+out, 30, ":natdb_p_%zu", ++count);
            if (n <= 0 || n >= 30) { why = "too many parameters"; goto failed; }
            out += (size_t)n;
            ++i;
            continue;
        } else if (c == ';') {
            why = "one SQL command only; omit the SQL terminator";
            goto failed;
        } else if (c == ':' && i+1 < length &&
                   (identifier((unsigned char)sql[i+1]) || sql[i+1]=='"')) {
            why = "use positional ? parameters instead of native named binds";
            goto failed;
        } else {
            ++i;
        }
        memcpy(result+out, sql+start, i-start);
        out += i-start;
    }
    result[out] = 0;
    *parameters = count;
    return result;
failed:
    free(result);
    snprintf(error, 512, "%s", why);
    return NULL;
}
