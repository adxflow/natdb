/*
 * Native MySQL/MariaDB ABI adapter. MYSQL_BIND and MYSQL_FIELD are defined
 * by the installed client headers, not duplicated in Ada. All handles are
 * private; parameters are copied and all execution uses native statements.
 */
#include <mysql.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <stdio.h>
#include <limits.h>

typedef __typeof__(*(((MYSQL_BIND *)0)->is_null)) bind_bool;

enum { K_NULL, K_INTEGER, K_REAL, K_DECIMAL, K_TEXT, K_TIMESTAMP,
       K_BINARY, K_OTHER };

typedef struct {
    MYSQL *native;
    size_t statements;
    int owner;
    char error[512];
} db_t;

typedef struct {
    unsigned long length;
    bind_bool null_value;
    int bound;
} input_t;

typedef struct {
    unsigned long length;
    bind_bool null_value;
    bind_bool truncated;
    unsigned char bytes[64];
    union {
        long long signed_integer;
        unsigned long long unsigned_integer;
        double real;
    } number;
} output_t;

typedef struct {
    db_t *db;
    MYSQL_STMT *native;
    MYSQL_RES *metadata;
    unsigned long parameters;
    unsigned int columns;
    /* Prepared metadata is not proof of an executed result set. */
    int has_result;
    MYSQL_BIND *inputs, *outputs;
    input_t *input;
    output_t *output;
    char error[512];
} stmt_t;

static int fail(char *dest, const char *message)
{
    snprintf(dest, 512, "%s", message && *message ? message : "native MySQL error");
    return -1;
}

static int db_error(db_t *db)
{
    return fail(db->error, mysql_error(db->native));
}

static int stmt_error(stmt_t *s)
{
    return fail(s->error, mysql_stmt_error(s->native));
}

static void destroy_db(db_t *db)
{
    mysql_close(db->native);
    free(db);
}

const char *natdb_mysql_db_error(db_t *db) { return db->error; }
const char *natdb_mysql_stmt_error(stmt_t *s) { return s->error; }

static int query(db_t *db, const char *sql, unsigned long length)
{
    int next;
    if (mysql_real_query(db->native, sql, length)) return db_error(db);
    do {
        MYSQL_RES *result = mysql_store_result(db->native);
        if (result) mysql_free_result(result);
        else if (mysql_field_count(db->native)) return db_error(db);
        next = mysql_next_result(db->native);
    } while (next == 0);
    return next > 0 ? db_error(db) : 0;
}

db_t *natdb_mysql_open(const char *host, const char *user, const char *password,
                       const char *database, unsigned int port, char *error)
{
    db_t *db = calloc(1, sizeof(*db));
    if (!db) { fail(error, "out of memory"); return NULL; }
    db->native = mysql_init(NULL);
    if (!db->native) { free(db); fail(error, "mysql_init failed"); return NULL; }
    /* No CLIENT_MULTI_STATEMENTS; CLIENT_FOUND_ROWS counts matched UPDATEs. */
    if (mysql_options(db->native, MYSQL_SET_CHARSET_NAME, "utf8mb4") ||
        !mysql_real_connect(db->native, host, user, password, database, port,
                            NULL, CLIENT_FOUND_ROWS) ||
        mysql_set_character_set(db->native, "utf8mb4")) {
        fail(error, mysql_error(db->native));
        destroy_db(db);
        return NULL;
    }
    db->owner = 1;
    const char *settings[] = {
        "SET SESSION time_zone = '+00:00'",
        "SET SESSION default_storage_engine = InnoDB",
        "SET SESSION sql_mode = CONCAT_WS(',', NULLIF(@@session.sql_mode, ''), 'STRICT_ALL_TABLES')"
    };
    for (size_t i = 0; i < sizeof(settings) / sizeof(settings[0]); ++i) {
        if (query(db, settings[i], (unsigned long)strlen(settings[i]))) {
            fail(error, db->error);
            destroy_db(db);
            return NULL;
        }
    }
    return db;
}

int natdb_mysql_close(db_t *db)
{
    if (db->statements) return fail(db->error, "connection has active statements");
    destroy_db(db);
    return 0;
}

void natdb_mysql_abandon(db_t *db)
{
    /* A finalizer cannot raise. Defer native close until the last statement. */
    db->owner = 0;
    if (!db->statements) destroy_db(db);
}

int natdb_mysql_query(db_t *db, const char *sql, unsigned long length)
{
    return query(db, sql, length);
}

static void clear_inputs(stmt_t *s)
{
    if (s->inputs) {
        for (unsigned long i = 0; i < s->parameters; ++i) {
            free(s->inputs[i].buffer);
            memset(&s->inputs[i], 0, sizeof(s->inputs[i]));
        }
    }
    if (s->input) memset(s->input, 0, s->parameters * sizeof(*s->input));
}

static void clear_outputs(stmt_t *s)
{
    free(s->outputs);
    free(s->output);
    s->outputs = NULL;
    s->output = NULL;
}

static void dispose_stmt(stmt_t *s)
{
    /* Close the native statement before releasing any bind storage. */
    if (s->native) mysql_stmt_close(s->native);
    if (s->metadata) mysql_free_result(s->metadata);
    clear_inputs(s);
    clear_outputs(s);
    free(s->inputs);
    free(s->input);
    free(s);
}

static int metadata(stmt_t *s)
{
    if (s->metadata) mysql_free_result(s->metadata);
    s->metadata = mysql_stmt_result_metadata(s->native);
    s->columns = mysql_stmt_field_count(s->native);
    if (s->columns && !s->metadata) return stmt_error(s);
    return 0;
}

stmt_t *natdb_mysql_prepare(db_t *db, const char *sql, unsigned long length)
{
    stmt_t *s = calloc(1, sizeof(*s));
    if (!s) { fail(db->error, "out of memory"); return NULL; }
    s->db = db;
    s->native = mysql_stmt_init(db->native);
    if (!s->native) { db_error(db); dispose_stmt(s); return NULL; }
    if (mysql_stmt_prepare(s->native, sql, length)) {
        fail(db->error, mysql_stmt_error(s->native));
        dispose_stmt(s);
        return NULL;
    }
    s->parameters = mysql_stmt_param_count(s->native);
    if (s->parameters) {
        s->inputs = calloc(s->parameters, sizeof(*s->inputs));
        s->input = calloc(s->parameters, sizeof(*s->input));
        if (!s->inputs || !s->input) {
            fail(db->error, "out of memory"); dispose_stmt(s); return NULL;
        }
    }
    if (metadata(s)) { fail(db->error, s->error); dispose_stmt(s); return NULL; }
    ++db->statements;
    return s;
}

void natdb_mysql_stmt_close(stmt_t *s)
{
    db_t *db = s->db;
    dispose_stmt(s);
    --db->statements;
    if (!db->owner && !db->statements) destroy_db(db);
}

int natdb_mysql_stmt_alive(stmt_t *s) { return s->db->owner; }
unsigned long natdb_mysql_param_count(stmt_t *s) { return s->parameters; }
unsigned int natdb_mysql_column_count(stmt_t *s) { return s->columns; }

static int bind_input(stmt_t *s, unsigned long i, enum enum_field_types type,
                      const void *value, unsigned long length)
{
    if (i >= s->parameters) return fail(s->error, "invalid parameter index");
    if (length == ULONG_MAX) return fail(s->error, "parameter too large");
    void *copy = NULL;
    if (type != MYSQL_TYPE_NULL) {
        copy = malloc((size_t)length + 1);
        if (!copy) return fail(s->error, "out of memory");
        if (length) memcpy(copy, value, length);
        ((unsigned char *)copy)[length] = 0;
    }
    MYSQL_BIND *b = &s->inputs[i];
    input_t *p = &s->input[i];
    free(b->buffer);
    memset(b, 0, sizeof(*b));
    p->length = length;
    p->null_value = (type == MYSQL_TYPE_NULL);
    p->bound = 1;
    b->buffer_type = type;
    b->buffer = copy;
    b->buffer_length = length;
    b->length = &p->length;
    b->is_null = &p->null_value;
    return 0;
}

int natdb_mysql_bind_integer(stmt_t *s, unsigned long i, int64_t value)
{ return bind_input(s, i, MYSQL_TYPE_LONGLONG, &value, sizeof(value)); }
int natdb_mysql_bind_real(stmt_t *s, unsigned long i, double value)
{ return bind_input(s, i, MYSQL_TYPE_DOUBLE, &value, sizeof(value)); }
int natdb_mysql_bind_text(stmt_t *s, unsigned long i, const void *v, unsigned long n)
{ return bind_input(s, i, MYSQL_TYPE_STRING, v, n); }
int natdb_mysql_bind_binary(stmt_t *s, unsigned long i, const void *v, unsigned long n)
{ return bind_input(s, i, MYSQL_TYPE_BLOB, v, n); }
int natdb_mysql_bind_null(stmt_t *s, unsigned long i)
{ return bind_input(s, i, MYSQL_TYPE_NULL, NULL, 0); }

int natdb_mysql_all_bound(stmt_t *s)
{
    for (unsigned long i = 0; i < s->parameters; ++i)
        if (!s->input[i].bound) return 0;
    return 1;
}

static int field_kind(const MYSQL_FIELD *f)
{
    switch (f->type) {
    case MYSQL_TYPE_NULL: return K_NULL;
    case MYSQL_TYPE_TINY: case MYSQL_TYPE_SHORT: case MYSQL_TYPE_LONG:
    case MYSQL_TYPE_LONGLONG: case MYSQL_TYPE_INT24: case MYSQL_TYPE_YEAR:
        return K_INTEGER;
    case MYSQL_TYPE_FLOAT: case MYSQL_TYPE_DOUBLE: return K_REAL;
    case MYSQL_TYPE_DECIMAL: case MYSQL_TYPE_NEWDECIMAL: return K_DECIMAL;
    case MYSQL_TYPE_TIMESTAMP: case MYSQL_TYPE_DATETIME: return K_TIMESTAMP;
    case MYSQL_TYPE_BIT: return K_BINARY;
    case MYSQL_TYPE_VARCHAR: case MYSQL_TYPE_VAR_STRING: case MYSQL_TYPE_STRING:
    case MYSQL_TYPE_TINY_BLOB: case MYSQL_TYPE_MEDIUM_BLOB:
    case MYSQL_TYPE_LONG_BLOB: case MYSQL_TYPE_BLOB:
    case MYSQL_TYPE_ENUM: case MYSQL_TYPE_SET:
        return f->charsetnr == 63 ? K_BINARY : K_TEXT;
    default: return K_OTHER;
    }
}

static enum enum_field_types output_type(stmt_t *s, unsigned int i)
{
    MYSQL_FIELD *f = mysql_fetch_field_direct(s->metadata, i);
    return field_kind(f) == K_BINARY ? MYSQL_TYPE_BLOB : MYSQL_TYPE_STRING;
}

/* Buffer native results so multiple live statements can be used independently.
 * Bind small buffers first; fetch_column reads the exact byte length on demand. */
static int bind_outputs(stmt_t *s)
{
    if (!s->columns) return 0;
    s->outputs = calloc(s->columns, sizeof(*s->outputs));
    s->output = calloc(s->columns, sizeof(*s->output));
    if (!s->outputs || !s->output) return fail(s->error, "out of memory");
    for (unsigned int i = 0; i < s->columns; ++i) {
        MYSQL_BIND *b = &s->outputs[i];
        output_t *p = &s->output[i];
        MYSQL_FIELD *f = mysql_fetch_field_direct(s->metadata, i);
        int kind = field_kind(f);
        if (kind == K_INTEGER) {
            b->buffer_type = MYSQL_TYPE_LONGLONG;
            b->is_unsigned = (f->flags & UNSIGNED_FLAG) != 0;
            b->buffer = b->is_unsigned ? (void *)&p->number.unsigned_integer :
                                         (void *)&p->number.signed_integer;
            b->buffer_length = sizeof(p->number.signed_integer);
        } else if (kind == K_REAL) {
            b->buffer_type = MYSQL_TYPE_DOUBLE;
            b->buffer = &p->number.real;
            b->buffer_length = sizeof(p->number.real);
        } else {
            b->buffer_type = output_type(s, i);
            b->buffer = p->bytes;
            b->buffer_length = sizeof(p->bytes);
        }
        b->length = &p->length;
        b->is_null = &p->null_value;
        b->error = &p->truncated;
    }
    if (mysql_stmt_bind_result(s->native, s->outputs) ||
        mysql_stmt_store_result(s->native)) return stmt_error(s);
    return 0;
}

/* Some clients report "Statement has no result set" when free_result is
 * called on a prepared-only, already reset or non-query statement.
 * Keep track of actual executed results, independent of column metadata. */
static int free_stmt_result(stmt_t *s)
{
    if (!s->has_result) return 0;
    if (mysql_stmt_free_result(s->native)) return stmt_error(s);
    s->has_result = 0;
    return 0;
}

/* Stored procedures/multiple result sets are outside the common interface.
 * Drain them before reporting that limitation. */
static int reject_extra_results(stmt_t *s)
{
    if (!mysql_stmt_more_results(s->native)) return 0;
    int next;
    do {
        if (free_stmt_result(s)) return -1;
        next = mysql_stmt_next_result(s->native);
        if (next == 0) {
            s->has_result = mysql_stmt_field_count(s->native) != 0;
            if (s->has_result && mysql_stmt_store_result(s->native))
                return stmt_error(s);
        }
    } while (next == 0);
    return fail(s->error, "multiple result sets are not supported");
}

int natdb_mysql_stmt_execute(stmt_t *s)
{
    if (s->parameters && mysql_stmt_bind_param(s->native, s->inputs))
        return stmt_error(s);
    if (mysql_stmt_execute(s->native)) return stmt_error(s);
    s->has_result = mysql_stmt_field_count(s->native) != 0;
    if (metadata(s) || bind_outputs(s)) return -1;
    return reject_extra_results(s);
}

int natdb_mysql_stmt_next(stmt_t *s)
{
    for (unsigned int i = 0; i < s->columns; ++i) {
        s->output[i].length = 0;
        s->output[i].null_value = 0;
        s->output[i].truncated = 0;
    }
    int code = mysql_stmt_fetch(s->native);
    if (code == MYSQL_NO_DATA) return 0;
    if (code == 0 || code == MYSQL_DATA_TRUNCATED) {
        for (unsigned int i = 0; i < s->columns; ++i) {
            if (s->output[i].truncated &&
                (s->outputs[i].buffer_type == MYSQL_TYPE_DOUBLE ||
                 s->outputs[i].buffer_type == MYSQL_TYPE_LONGLONG))
                return fail(s->error, "numeric result out of range");
        }
        return 1;
    }
    return stmt_error(s);
}

int natdb_mysql_stmt_reset(stmt_t *s)
{
    if (free_stmt_result(s)) return -1;
    if (mysql_stmt_reset(s->native)) return stmt_error(s);
    clear_outputs(s);
    clear_inputs(s);
    return 0;
}

uint64_t natdb_mysql_affected_rows(stmt_t *s)
{
    return s->columns ? 0 : (uint64_t)mysql_stmt_affected_rows(s->native);
}

const char *natdb_mysql_column_name(stmt_t *s, unsigned int i)
{
    return mysql_fetch_field_direct(s->metadata, i)->name;
}

int natdb_mysql_column_kind(stmt_t *s, unsigned int i)
{
    return s->output[i].null_value ? K_NULL :
        field_kind(mysql_fetch_field_direct(s->metadata, i));
}

/* Typed numerics are retrieved in native format, avoiding string rounding. */
int natdb_mysql_read_integer(stmt_t *s, unsigned int i, int64_t *value)
{
    output_t *p = &s->output[i];
    if (s->outputs[i].is_unsigned) {
        if (p->number.unsigned_integer > INT64_MAX) return -1;
        *value = (int64_t)p->number.unsigned_integer;
    } else {
        *value = (int64_t)p->number.signed_integer;
    }
    return 0;
}

double natdb_mysql_read_real(stmt_t *s, unsigned int i)
{
    output_t *p = &s->output[i];
    if (s->outputs[i].buffer_type == MYSQL_TYPE_DOUBLE) return p->number.real;
    if (s->outputs[i].is_unsigned) return (double)p->number.unsigned_integer;
    return (double)p->number.signed_integer;
}

unsigned long natdb_mysql_column_length(stmt_t *s, unsigned int i)
{
    return s->output[i].length;
}

int natdb_mysql_read_column(stmt_t *s, unsigned int i, void *dest, unsigned long size)
{
    output_t *p = &s->output[i];
    if (size <= p->length) return fail(s->error, "result buffer too small");
    if (!p->truncated && p->length < sizeof(p->bytes)) {
        memcpy(dest, p->bytes, p->length);
        return 0;
    }
    MYSQL_BIND b;
    memset(&b, 0, sizeof(b));
    b.buffer_type = output_type(s, i);
    b.buffer = dest;
    b.buffer_length = size;
    if (mysql_stmt_fetch_column(s->native, &b, i, 0)) return stmt_error(s);
    return 0;
}
