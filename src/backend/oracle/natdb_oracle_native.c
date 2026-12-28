/* Native OCI adapter. Compile against the installed Instant Client SDK.
 * Public types, state checks and limited-controlled lifetimes stay in Ada. */
#include <oci.h>
#include "natdb_oracle_sql.h"
#include <limits.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

enum { K_NULL, K_INTEGER, K_REAL, K_DECIMAL, K_TEXT, K_TIMESTAMP, K_BINARY, K_OTHER };
enum { I_UNBOUND, I_NULL, I_INTEGER, I_REAL, I_TEXT, I_DECIMAL, I_TIMESTAMP, I_BINARY };
enum { AL32UTF8_ID = 873 };

typedef struct {
    OCIEnv *env;
    OCIError *err;
    OCISvcCtx *svc;
    unsigned long statements;
    int owner, in_transaction;
    char error[512];
} db_t;

typedef struct {
    int kind;
    sb2 indicator;
    ub2 actual_length;
    void *data;
    unsigned long length;
    int64_t integer;
    double real;
    int year, month, day, hour, minute, second;
    unsigned int nanoseconds;
    OCILobLocator *lob;
    OCIDateTime *stamp;
    int temporary;
    OCIBind *bind;
} input_t;

typedef struct {
    char *name;
    int kind, is_number, is_lob, lob_valid;
    sb1 scale;
    sb2 indicator;
    ub4 length;
    ub2 code;
    OCIDefine *define;
    OCINumber number;
    double real;
    OCILobLocator *lob;
    OCIDateTime *stamp;
    unsigned char *data;
    size_t capacity, used;
} output_t;

typedef struct {
    db_t *db;
    OCIStmt *native;
    char *sql;
    size_t parameters;
    ub4 columns;
    uint64_t affected;
    ub2 type;
    input_t *input;
    output_t *output;
    int row;
    char error[512];
} stmt_t;

static int fail(char error[512], const char *message)
{
    snprintf(error, 512, "%s", message);
    return -1;
}

static int check(db_t *db, sword rc, char error[512], const char *operation)
{
    if (rc == OCI_SUCCESS) return 0;
    OraText msg[384] = {0};
    sb4 code = 0;
    if (db->err && (rc == OCI_ERROR || rc == OCI_SUCCESS_WITH_INFO))
        (void)OCIErrorGet(db->err, 1, NULL, &code, msg, sizeof msg, OCI_HTYPE_ERROR);
    msg[sizeof msg - 1] = 0;
    snprintf(error, 512, "%s: OCI status %d, ORA %d: %s",
             operation, (int)rc, (int)code, (const char *)msg);
    return -1;
}

#define DB_CALL(db, call) check((db), (call), (db)->error, #call)
#define ST_CALL(s, call) check((s)->db, (call), (s)->error, #call)

static void destroy_db(db_t *db)
{
    if (!db) return;
    if (db->svc) {
        (void)OCITransRollback(db->svc, db->err, OCI_DEFAULT);
        (void)OCILogoff(db->svc, db->err);
    }
    if (db->err) (void)OCIHandleFree(db->err, OCI_HTYPE_ERROR);
    if (db->env) (void)OCIHandleFree(db->env, OCI_HTYPE_ENV);
    free(db);
}

static int session_sql(db_t *db, const char *sql)
{
    OCIStmt *stmt = NULL;
    int rc = DB_CALL(db, OCIStmtPrepare2(db->svc, &stmt, db->err,
                     (const OraText *)sql, (ub4)strlen(sql), NULL, 0,
                     OCI_NTV_SYNTAX, OCI_DEFAULT));
    if (!rc) rc = DB_CALL(db, OCIStmtExecute(db->svc, stmt, db->err, 1, 0,
                                             NULL, NULL, OCI_DEFAULT));
    if (stmt) (void)OCIStmtRelease(stmt, db->err, NULL, 0, OCI_DEFAULT);
    return rc;
}

void *natdb_oracle_open(const char *host, const char *user, const char *password,
                       const char *service, unsigned port, char error[512])
{
    db_t *db = calloc(1, sizeof *db);
    if (!db) { fail(error, "out of memory"); return NULL; }
    char target[1024];
    int n = snprintf(target, sizeof target, "//%s:%u/%s", host, port, service);
    if (n < 0 || (size_t)n >= sizeof target) {
        fail(db->error, "Oracle connect descriptor too long");
        goto failed;
    }
    if (DB_CALL(db, OCIEnvNlsCreate(&db->env, OCI_THREADED, NULL, NULL, NULL,
                                  NULL, 0, NULL, AL32UTF8_ID, 0))) goto failed;
    if (DB_CALL(db, OCIHandleAlloc(db->env, (void **)&db->err,
                                  OCI_HTYPE_ERROR, 0, NULL))) goto failed;
    if (strlen(user) > UINT32_MAX || strlen(password) > UINT32_MAX) {
        fail(db->error, "connection option too long"); goto failed;
    }
    if (DB_CALL(db, OCILogon2(db->env, db->err, &db->svc,
                            (const OraText *)user, (ub4)strlen(user),
                            (const OraText *)password, (ub4)strlen(password),
                            (const OraText *)target, (ub4)n, OCI_DEFAULT))) goto failed;
    if (session_sql(db, "ALTER SESSION SET NLS_NUMERIC_CHARACTERS = '.,'") ||
        session_sql(db, "ALTER SESSION SET NLS_DATE_FORMAT = 'YYYY-MM-DD HH24:MI:SS'") ||
        session_sql(db, "ALTER SESSION SET NLS_TIMESTAMP_FORMAT = 'YYYY-MM-DD HH24:MI:SS.FF9'") ||
        session_sql(db, "ALTER SESSION SET TIME_ZONE = '+00:00'")) goto failed;
    db->owner = 1;
    return db;
failed:
    snprintf(error, 512, "%s", db->error);
    destroy_db(db);
    return NULL;
}

const char *natdb_oracle_db_error(db_t *db) { return db->error; }
const char *natdb_oracle_stmt_error(stmt_t *s) { return s->error; }

int natdb_oracle_close(db_t *db)
{
    if (db->statements) return fail(db->error, "close all statements first");
    if (DB_CALL(db, OCITransRollback(db->svc, db->err, OCI_DEFAULT))) return -1;
    destroy_db(db);
    return 0;
}

void natdb_oracle_abandon(db_t *db)
{
    db->owner = 0;
    (void)OCITransRollback(db->svc, db->err, OCI_DEFAULT);
    if (!db->statements) destroy_db(db);
}

int natdb_oracle_begin(db_t *db)
{
    if (db->in_transaction) return fail(db->error, "nested transactions are not supported");
    /* Oracle starts the native transaction on the first write.
     * Disable commit-on-success for subsequent DML until commit/rollback. */
    db->in_transaction = 1;
    return 0;
}

int natdb_oracle_commit(db_t *db)
{
    if (DB_CALL(db, OCITransCommit(db->svc, db->err, OCI_DEFAULT))) return -1;
    db->in_transaction = 0;
    return 0;
}

int natdb_oracle_rollback(db_t *db)
{
    if (DB_CALL(db, OCITransRollback(db->svc, db->err, OCI_DEFAULT))) return -1;
    db->in_transaction = 0;
    return 0;
}

static void clear_input(db_t *db, input_t *p)
{
    if (p->lob) {
        if (p->temporary) (void)OCILobFreeTemporary(db->svc, db->err, p->lob);
        (void)OCIDescriptorFree(p->lob, OCI_DTYPE_LOB);
    }
    if (p->stamp) (void)OCIDescriptorFree(p->stamp, OCI_DTYPE_TIMESTAMP);
    free(p->data);
    memset(p, 0, sizeof *p);
}

static void clear_lob_row(db_t *db, output_t *p)
{
    if (!p->is_lob) return;
    if (p->lob && p->lob_valid) {
        boolean temporary = FALSE;
        if (OCILobIsTemporary(db->env, db->err, p->lob, &temporary) == OCI_SUCCESS &&
            temporary)
            (void)OCILobFreeTemporary(db->svc, db->err, p->lob);
    }
    p->lob_valid = 0;
    free(p->data);
    p->data = NULL;
    p->used = 0;
    p->capacity = 0;
}

static void clear_outputs(stmt_t *s)
{
    if (s->output) for (ub4 i = 0; i < s->columns; ++i) {
        output_t *p = &s->output[i];
        clear_lob_row(s->db, p);
        if (p->lob) (void)OCIDescriptorFree(p->lob, OCI_DTYPE_LOB);
        if (p->stamp) (void)OCIDescriptorFree(p->stamp, OCI_DTYPE_TIMESTAMP);
        free(p->data);
        free(p->name);
    }
    free(s->output);
    s->output = NULL;
    s->columns = 0;
    s->row = 0;
}

static void release_statement(stmt_t *s)
{
    if (s->output) for (ub4 i = 0; i < s->columns; ++i)
        clear_lob_row(s->db, &s->output[i]);
    if (s->native) (void)OCIStmtRelease(s->native, s->db->err, NULL, 0, OCI_DEFAULT);
    s->native = NULL;
    clear_outputs(s);
    if (s->input) for (size_t i = 0; i < s->parameters; ++i)
        clear_input(s->db, &s->input[i]);
}

static void dispose_stmt(stmt_t *s)
{
    if (!s) return;
    release_statement(s);
    free(s->input);
    free(s->sql);
    free(s);
}

static int prepare_native(stmt_t *s)
{
    db_t *db = s->db;
    size_t length = strlen(s->sql);
    if (length > UINT32_MAX) return fail(s->error, "SQL exceeds OCI length range");
    if (ST_CALL(s, OCIStmtPrepare2(db->svc, &s->native, db->err,
                                 (const OraText *)s->sql, (ub4)length,
                                 NULL, 0, OCI_NTV_SYNTAX, OCI_DEFAULT))) return -1;
    return ST_CALL(s, OCIAttrGet(s->native, OCI_HTYPE_STMT, &s->type,
                                 NULL, OCI_ATTR_STMT_TYPE, db->err));
}

void *natdb_oracle_prepare(db_t *db, const char *sql, unsigned long length)
{
    stmt_t *s = calloc(1, sizeof *s);
    if (!s) { fail(db->error, "out of memory"); return NULL; }
    s->db = db;
    s->sql = natdb_oracle_sql(sql, length, &s->parameters, s->error);
    if (!s->sql) goto failed;
    if (s->parameters > UINT32_MAX) { fail(s->error, "too many parameters"); goto failed; }
    if (s->parameters) {
        s->input = calloc(s->parameters, sizeof *s->input);
        if (!s->input) { fail(s->error, "out of memory"); goto failed; }
    }
    if (prepare_native(s)) goto failed;
    ++db->statements;
    return s;
failed:
    snprintf(db->error, sizeof db->error, "%s", s->error);
    dispose_stmt(s);
    return NULL;
}

void natdb_oracle_stmt_close(stmt_t *s)
{
    db_t *db = s->db;
    dispose_stmt(s);
    --db->statements;
    if (!db->owner && !db->statements) destroy_db(db);
}

int natdb_oracle_stmt_alive(stmt_t *s) { return s->db->owner; }
unsigned long natdb_oracle_param_count(stmt_t *s) { return s->parameters; }
unsigned int natdb_oracle_column_count(stmt_t *s) { return s->columns; }
uint64_t natdb_oracle_affected_rows(stmt_t *s) { return s->affected; }

static input_t *parameter(stmt_t *s, unsigned long i, int kind)
{
    if (i >= s->parameters) { fail(s->error, "invalid parameter index"); return NULL; }
    input_t *p = &s->input[i];
    clear_input(s->db, p);
    p->kind = kind;
    return p;
}

static int bind_bytes(stmt_t *s, unsigned long i, const void *value,
                      unsigned long length, int kind)
{
    if (length >= INT_MAX) return fail(s->error, "parameter exceeds Ada value range");
    input_t *p = parameter(s, i, kind);
    if (!p) return -1;
    p->data = malloc((size_t)length + 1);
    if (!p->data) { p->kind = I_UNBOUND; return fail(s->error, "out of memory"); }
    if (length) memcpy(p->data, value, length);
    ((unsigned char *)p->data)[length] = 0;
    p->length = length;
    return 0;
}

int natdb_oracle_bind_integer(stmt_t *s, unsigned long i, int64_t v)
{
    input_t *p = parameter(s, i, I_INTEGER);
    if (!p) return -1;
    p->integer = v;
    return 0;
}

int natdb_oracle_bind_real(stmt_t *s, unsigned long i, double v)
{
    input_t *p = parameter(s, i, I_REAL);
    if (!p) return -1;
    p->real = v;
    return 0;
}

int natdb_oracle_bind_text(stmt_t *s, unsigned long i, const void *v, unsigned long n)
{ return bind_bytes(s, i, v, n, I_TEXT); }
int natdb_oracle_bind_decimal(stmt_t *s, unsigned long i, const void *v, unsigned long n)
{ return bind_bytes(s, i, v, n, I_DECIMAL); }
int natdb_oracle_bind_binary(stmt_t *s, unsigned long i, const void *v, unsigned long n)
{ return bind_bytes(s, i, v, n, I_BINARY); }

int natdb_oracle_bind_timestamp(stmt_t *s, unsigned long i, int y, int m, int d,
                              int h, int min, int sec, unsigned ns)
{
    input_t *p = parameter(s, i, I_TIMESTAMP);
    if (!p) return -1;
    p->year = y; p->month = m; p->day = d;
    p->hour = h; p->minute = min; p->second = sec; p->nanoseconds = ns;
    return 0;
}

int natdb_oracle_bind_null(stmt_t *s, unsigned long i)
{
    input_t *p = parameter(s, i, I_NULL);
    if (!p) return -1;
    p->indicator = -1;
    return 0;
}

int natdb_oracle_all_bound(stmt_t *s)
{
    for (size_t i = 0; i < s->parameters; ++i)
        if (!s->input[i].kind) return 0;
    return 1;
}

static int input_lob(stmt_t *s, input_t *p, int text)
{
    db_t *db = s->db;
    if (ST_CALL(s, OCIDescriptorAlloc(db->env, (void **)&p->lob,
                                    OCI_DTYPE_LOB, 0, NULL))) return -1;
    if (ST_CALL(s, OCILobCreateTemporary(db->svc, db->err, p->lob,
                                      text ? AL32UTF8_ID : 0, SQLCS_IMPLICIT,
                                      text ? OCI_TEMP_CLOB : OCI_TEMP_BLOB,
                                      FALSE, OCI_DURATION_SESSION))) return -1;
    p->temporary = 1;
    if (p->length) {
        oraub8 bytes = p->length, chars = 0;
        if (ST_CALL(s, OCILobWrite2(db->svc, db->err, p->lob, &bytes,
                                   text ? &chars : NULL, 1, p->data,
                                   p->length, OCI_ONE_PIECE, NULL, NULL,
                                   text ? AL32UTF8_ID : 0, SQLCS_IMPLICIT))) return -1;
        if (bytes != p->length) return fail(s->error, "incomplete LOB write");
    }
    return 0;
}

static int bind_inputs(stmt_t *s)
{
    db_t *db = s->db;
    for (size_t i = 0; i < s->parameters; ++i) {
        input_t *p = &s->input[i];
        ub2 type;
        void *value;
        sb4 size;
        switch (p->kind) {
        case I_NULL:
            type = SQLT_CHR; value = &p->integer; size = 1; break;
        case I_INTEGER:
            type = SQLT_INT; value = &p->integer; size = sizeof p->integer; break;
        case I_REAL:
            type = SQLT_BDOUBLE; value = &p->real; size = sizeof p->real; break;
        case I_TIMESTAMP:
            if (ST_CALL(s, OCIDescriptorAlloc(db->env, (void **)&p->stamp,
                                             OCI_DTYPE_TIMESTAMP, 0, NULL))) return -1;
            if (ST_CALL(s, OCIDateTimeConstruct(db->env, db->err, p->stamp,
                         (sb2)p->year, (ub1)p->month, (ub1)p->day, (ub1)p->hour,
                         (ub1)p->minute, (ub1)p->second, p->nanoseconds,
                         NULL, 0))) return -1;
            type = SQLT_TIMESTAMP; value = &p->stamp; size = sizeof p->stamp; break;
        case I_TEXT:
            if (p->length && p->length <= 4000) {
                type = SQLT_CHR; value = p->data; size = (sb4)p->length; break;
            }
            if (input_lob(s, p, 1)) return -1;
            type = SQLT_CLOB; value = &p->lob; size = sizeof p->lob; break;
        case I_DECIMAL:
            type = SQLT_CHR; value = p->data; size = (sb4)p->length; break;
        case I_BINARY:
            if (input_lob(s, p, 0)) return -1;
            type = SQLT_BLOB; value = &p->lob; size = sizeof p->lob; break;
        default: return fail(s->error, "unbound parameter");
        }
        /* Explicit length prevents OCI from trimming trailing blanks. */
        p->actual_length = p->indicator == -1 ? 0 : (type == SQLT_CHR ? (ub2)size : 0);
        if (ST_CALL(s, OCIBindByPos(s->native, &p->bind, db->err, (ub4)i+1,
                    value, size, type, &p->indicator,
                    type == SQLT_CHR ? &p->actual_length : NULL, NULL, 0, NULL,
                    OCI_DEFAULT))) return -1;
    }
    return 0;
}

static int allocate_data(stmt_t *s, output_t *p, size_t capacity)
{
    if (!capacity || capacity > INT_MAX) return fail(s->error, "result exceeds Ada array range");
    p->data = malloc(capacity);
    if (!p->data) return fail(s->error, "out of memory");
    p->capacity = capacity;
    return 0;
}

static int define_column(stmt_t *s, ub4 i)
{
    db_t *db = s->db;
    output_t *p = &s->output[i];
    OCIParam *param = NULL;
    ub2 native_type = 0, declared_size = 0, type;
    OraText *name = NULL;
    ub4 name_length = 0;
    void *buffer = NULL;
    sb8 size = 0;
    int rc = -1;
    if (ST_CALL(s, OCIParamGet(s->native, OCI_HTYPE_STMT, db->err,
                              (void **)&param, i+1))) goto done;
    if (ST_CALL(s, OCIAttrGet(param, OCI_DTYPE_PARAM, &native_type, NULL,
                             OCI_ATTR_DATA_TYPE, db->err)) ||
        ST_CALL(s, OCIAttrGet(param, OCI_DTYPE_PARAM, &declared_size, NULL,
                             OCI_ATTR_DATA_SIZE, db->err)) ||
        ST_CALL(s, OCIAttrGet(param, OCI_DTYPE_PARAM, &name, &name_length,
                             OCI_ATTR_NAME, db->err))) goto done;
    p->name = malloc((size_t)name_length + 1);
    if (!p->name) { fail(s->error, "out of memory"); goto done; }
    if (name_length) memcpy(p->name, name, name_length);
    p->name[name_length] = 0;

    switch (native_type) {
    case SQLT_NUM: case SQLT_INT: case SQLT_FLT: case SQLT_VNU:
        p->is_number = 1; p->kind = K_DECIMAL;
        if (ST_CALL(s, OCIAttrGet(param, OCI_DTYPE_PARAM, &p->scale,
                                 NULL, OCI_ATTR_SCALE, db->err))) goto done;
        type = SQLT_VNU; buffer = &p->number; size = sizeof p->number;
        if (allocate_data(s, p, 256)) goto done;
        break;
    case SQLT_IBFLOAT: case SQLT_IBDOUBLE:
        p->kind = K_REAL; type = SQLT_BDOUBLE;
        buffer = &p->real; size = sizeof p->real; break;
    case SQLT_CLOB: case SQLT_BLOB:
        if (native_type == SQLT_CLOB) {
            ub1 form = 0;
            if (ST_CALL(s, OCIAttrGet(param, OCI_DTYPE_PARAM, &form, NULL,
                                      OCI_ATTR_CHARSET_FORM, db->err))) goto done;
            if (form == SQLCS_NCHAR) {
                fail(s->error, "NCLOB result columns are not supported"); goto done;
            }
        }
        p->is_lob = 1;
        p->kind = native_type == SQLT_CLOB ? K_TEXT : K_BINARY;
        if (ST_CALL(s, OCIDescriptorAlloc(db->env, (void **)&p->lob,
                                         OCI_DTYPE_LOB, 0, NULL))) goto done;
        type = native_type; buffer = &p->lob; size = sizeof p->lob; break;
    case SQLT_TIMESTAMP:
        p->kind = K_TIMESTAMP;
        if (ST_CALL(s, OCIDescriptorAlloc(db->env, (void **)&p->stamp,
                                         OCI_DTYPE_TIMESTAMP, 0, NULL))) goto done;
        type = SQLT_TIMESTAMP; buffer = &p->stamp; size = sizeof p->stamp;
        if (allocate_data(s, p, 64)) goto done;
        break;
    case SQLT_DAT:
        p->kind = K_TIMESTAMP; type = SQLT_CHR;
        if (allocate_data(s, p, 64)) goto done;
        buffer = p->data; size = (sb8)p->capacity; break;
    case SQLT_CHR: case SQLT_AFC: case SQLT_VCS: case SQLT_AVC:
        p->kind = K_TEXT; type = SQLT_CHR;
        if (allocate_data(s, p, (size_t)declared_size * 4 + 1)) goto done;
        buffer = p->data; size = (sb8)p->capacity; break;
    case SQLT_BIN:
        p->kind = K_BINARY; type = SQLT_BIN;
        if (allocate_data(s, p, (size_t)declared_size + 1)) goto done;
        buffer = p->data; size = (sb8)p->capacity; break;
    default:
        fail(s->error, "unsupported Oracle result column type"); goto done;
    }
    p->indicator = -1;
    rc = ST_CALL(s, OCIDefineByPos2(s->native, &p->define, db->err, i+1,
                 buffer, size, type, &p->indicator, &p->length, &p->code, OCI_DEFAULT));
done:
    if (param) (void)OCIDescriptorFree(param, OCI_DTYPE_PARAM);
    return rc;
}

static int is_dml(ub2 type)
{
    return type == OCI_STMT_INSERT || type == OCI_STMT_UPDATE ||
           type == OCI_STMT_DELETE || type == OCI_STMT_MERGE;
}

int natdb_oracle_stmt_execute(stmt_t *s)
{
    db_t *db = s->db;
    int select = s->type == OCI_STMT_SELECT;
    /* DDL commits implicitly in Oracle. Reject it in explicit transactions;
     * transaction control and PL/SQL are not part of this statement subset. */
    if (!select && !is_dml(s->type) &&
        (s->type != OCI_STMT_CREATE && s->type != OCI_STMT_DROP &&
         s->type != OCI_STMT_ALTER))
        return fail(s->error, "unsupported Oracle statement kind");
    if (db->in_transaction && !select && !is_dml(s->type))
        return fail(s->error, "DDL would implicitly commit the transaction");
    if (!natdb_oracle_all_bound(s)) return fail(s->error, "not all parameters are bound");
    if (bind_inputs(s)) return -1;
    ub4 mode = is_dml(s->type) && !db->in_transaction ?
               OCI_COMMIT_ON_SUCCESS : OCI_DEFAULT;
    if (ST_CALL(s, OCIStmtExecute(db->svc, s->native, db->err, select ? 0 : 1,
                                 0, NULL, NULL, mode))) return -1;
    if (select) {
        if (ST_CALL(s, OCIAttrGet(s->native, OCI_HTYPE_STMT, &s->columns,
                                 NULL, OCI_ATTR_PARAM_COUNT, db->err))) return -1;
        if (s->columns) {
            s->output = calloc(s->columns, sizeof *s->output);
            if (!s->output) return fail(s->error, "out of memory");
            for (ub4 i = 0; i < s->columns; ++i)
                if (define_column(s, i)) return -1;
        }
    } else if (is_dml(s->type)) {
#ifdef OCI_ATTR_UB8_ROW_COUNT
        ub8 rows = 0;
        if (ST_CALL(s, OCIAttrGet(s->native, OCI_HTYPE_STMT, &rows,
                                 NULL, OCI_ATTR_UB8_ROW_COUNT, db->err))) return -1;
#else
        ub4 rows = 0;
        if (ST_CALL(s, OCIAttrGet(s->native, OCI_HTYPE_STMT, &rows,
                                 NULL, OCI_ATTR_ROW_COUNT, db->err))) return -1;
#endif
        s->affected = rows;
    }
    return 0;
}

static int read_lob(stmt_t *s, output_t *p)
{
    db_t *db = s->db;
    oraub8 length = 0;
    int text = p->kind == K_TEXT;
    if (ST_CALL(s, OCILobGetLength2(db->svc, db->err, p->lob, &length))) return -1;
    if (length > (oraub8)(INT_MAX-1) / (text ? 4 : 1))
        return fail(s->error, "LOB exceeds Ada array range");
    size_t cap = (size_t)length * (text ? 4 : 1) + 1;
    if (allocate_data(s, p, cap)) return -1;
    if (!length) { p->used = 0; return 0; }
    oraub8 bytes = cap - 1, chars = text ? length : 0;
    if (ST_CALL(s, OCILobRead2(db->svc, db->err, p->lob, &bytes,
                  text ? &chars : NULL, 1, p->data, cap-1,
                  OCI_ONE_PIECE, NULL, NULL, text ? AL32UTF8_ID : 0,
                  SQLCS_IMPLICIT))) return -1;
    if (bytes > cap-1 || (text ? chars != length : bytes != length))
        return fail(s->error, "incomplete LOB read");
    p->used = (size_t)bytes;
    return 0;
}

static int finish_column(stmt_t *s, output_t *p)
{
    db_t *db = s->db;
    p->used = 0;
    if (p->indicator == -1) return 0;
    if (p->indicator != 0 || p->code)
        return fail(s->error, "truncated or invalid Oracle result");
    if (p->is_lob) return read_lob(s, p);
    if (p->is_number) {
        static const OraText fmt[] = "TM9";
        static const OraText nls[] = "NLS_NUMERIC_CHARACTERS='.,'";
        ub4 len = (ub4)p->capacity;
        boolean integral = FALSE;
        if (ST_CALL(s, OCINumberIsInt(db->err, &p->number, &integral))) return -1;
        p->kind = p->scale <= 0 && integral ? K_INTEGER : K_DECIMAL;
        if (p->kind == K_INTEGER) return 0;
        if (ST_CALL(s, OCINumberToText(db->err, &p->number, fmt, sizeof fmt-1,
                    nls, sizeof nls-1, &len, p->data))) return -1;
        if (len > p->capacity) return fail(s->error, "invalid numeric result length");
        /* TM9 can omit the leading zero of a fraction. Normalize for Ada. */
        while (len && p->data[len-1] == 0) --len;
        ub4 sign = len && (p->data[0] == '-' || p->data[0] == '+') ? 1 : 0;
        if (len > sign && p->data[sign] == '.') {
            if (len == p->capacity) return fail(s->error, "numeric result too long");
            memmove(p->data+sign+1, p->data+sign, len-sign);
            p->data[sign] = '0';
            ++len;
        }
        p->used = len;
    } else if (p->stamp) {
        sb2 y; ub1 m, d, h, min, sec; ub4 ns;
        if (ST_CALL(s, OCIDateTimeGetDate(db->env, db->err, p->stamp, &y, &m, &d)) ||
            ST_CALL(s, OCIDateTimeGetTime(db->env, db->err, p->stamp, &h, &min, &sec,
                                         &ns))) return -1;
        int n = snprintf((char *)p->data, p->capacity,
                         "%04d-%02u-%02u %02u:%02u:%02u.%09u",
                         (int)y, (unsigned)m, (unsigned)d, (unsigned)h,
                         (unsigned)min, (unsigned)sec, (unsigned)ns);
        if (n < 0 || (size_t)n >= p->capacity)
            return fail(s->error, "invalid timestamp result");
        p->used = (size_t)n;
    } else if (p->data) {
        if (p->length > p->capacity) return fail(s->error, "invalid result length");
        p->used = p->length;
    }
    return 0;
}

int natdb_oracle_stmt_next(stmt_t *s)
{
    db_t *db = s->db;
    s->row = 0;
    for (ub4 i = 0; i < s->columns; ++i) {
        clear_lob_row(db, &s->output[i]);
        s->output[i].indicator = -1;
        s->output[i].code = 0;
        s->output[i].length = 0;
    }
    sword rc = OCIStmtFetch2(s->native, db->err, 1, OCI_FETCH_NEXT, 0, OCI_DEFAULT);
    if (rc == OCI_NO_DATA) return 0;
    /* Track any returned temporary locators for cleanup even if a later
     * column cannot be decoded. */
    for (ub4 i = 0; i < s->columns; ++i) {
        output_t *p = &s->output[i];
        p->lob_valid = p->is_lob && p->indicator != -1;
    }
    if (ST_CALL(s, rc)) return -1;
    for (ub4 i = 0; i < s->columns; ++i)
        if (finish_column(s, &s->output[i])) return -1;
    s->row = 1;
    return 1;
}

int natdb_oracle_stmt_reset(stmt_t *s)
{
    release_statement(s);
    s->affected = 0;
    return prepare_native(s);
}

const char *natdb_oracle_column_name(stmt_t *s, unsigned int i)
{ return i < s->columns && s->output ? s->output[i].name : NULL; }

int natdb_oracle_column_kind(stmt_t *s, unsigned int i)
{
    if (!s->row || i >= s->columns) return K_OTHER;
    output_t *p = &s->output[i];
    return p->indicator == -1 ? K_NULL : p->kind;
}

unsigned long natdb_oracle_column_length(stmt_t *s, unsigned int i)
{ return i < s->columns && s->row ? s->output[i].used : 0; }

int natdb_oracle_read_column(stmt_t *s, unsigned int i, void *buffer,
                             unsigned long length)
{
    if (!s->row || i >= s->columns || s->output[i].indicator == -1)
        return fail(s->error, "no current result value");
    output_t *p = &s->output[i];
    if (length < p->used || (p->used && !p->data))
        return fail(s->error, "invalid output buffer");
    if (p->used) memcpy(buffer, p->data, p->used);
    return 0;
}

int natdb_oracle_read_integer(stmt_t *s, unsigned int i, int64_t *value)
{
    if (natdb_oracle_column_kind(s, i) != K_INTEGER) return -1;
    return ST_CALL(s, OCINumberToInt(s->db->err, &s->output[i].number,
                                    sizeof *value, OCI_NUMBER_SIGNED, value));
}

int natdb_oracle_read_real(stmt_t *s, unsigned int i, double *value)
{
    int kind = natdb_oracle_column_kind(s, i);
    if (kind == K_REAL) { *value = s->output[i].real; return 0; }
    if (kind == K_INTEGER)
        return ST_CALL(s, OCINumberToReal(s->db->err, &s->output[i].number,
                                         sizeof *value, value));
    return -1;
}

int natdb_oracle_query(db_t *db, const char *sql, unsigned long length)
{
    stmt_t *s = natdb_oracle_prepare(db, sql, length);
    if (!s) return -1;
    int rc = natdb_oracle_stmt_execute(s);
    if (rc) snprintf(db->error, sizeof db->error, "%s", s->error);
    natdb_oracle_stmt_close(s);
    return rc;
}
