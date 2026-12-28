#ifndef NATDB_ORACLE_SQL_H
#define NATDB_ORACLE_SQL_H
#include <stddef.h>

/* Convert portable positional markers, never parameter values.
 * Caller owns the returned buffer; NULL means invalid SQL or allocation error.
 * Native named bind markers and multiple statements are deliberately rejected.
 */
char *natdb_oracle_sql(const char *sql, size_t length, size_t *parameters,
                      char error[512]);
#endif
