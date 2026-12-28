#include "natdb_oracle_sql.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static void check(const char *sql, const char *want, size_t count)
{
    char error[512] = {0};
    size_t n = 0;
    char *result = natdb_oracle_sql(sql, strlen(sql), &n, error);
    if (!result || strcmp(result, want) || n != count) {
        fprintf(stderr, "SQL translation failed: %s: %s\n", sql, result ? result : error);
        free(result);
        exit(1);
    }
    free(result);
}

static void reject(const char *sql)
{
    char error[512] = {0};
    size_t n = 123;
    char *result = natdb_oracle_sql(sql, strlen(sql), &n, error);
    if (result || n || !error[0]) {
        fprintf(stderr, "Invalid SQL accepted: %s\n", sql);
        free(result);
        exit(1);
    }
}

int main(void)
{
    check("SELECT ? FROM dual WHERE ? = ?", "SELECT :natdb_p_1 FROM dual WHERE :natdb_p_2 = :natdb_p_3", 3);
    check("SELECT 'a?''b', \"a?\" /* ? :x ; */ FROM dual WHERE ? = ? -- ?\n",
          "SELECT 'a?''b', \"a?\" /* ? :x ; */ FROM dual WHERE :natdb_p_1 = :natdb_p_2 -- ?\n", 2);
    check("SELECT q'[?'foo; :x]', Q'{?}', q'!?''!', nq'<;?>', ? FROM dual",
          "SELECT q'[?'foo; :x]', Q'{?}', q'!?''!', nq'<;?>', :natdb_p_1 FROM dual", 1);
    check("SELECT q'(?;)' FROM dual", "SELECT q'(?;)' FROM dual", 0);
    check("SELECT 1 FROM dual -- ? ;", "SELECT 1 FROM dual -- ? ;", 0);
    reject("SELECT 1 FROM dual; SELECT 2 FROM dual");
    reject("SELECT :native FROM dual");
    reject("SELECT :1 FROM dual");
    reject("SELECT 'unterminated");
    reject("SELECT q'[unterminated'");
    reject("SELECT /* unclosed");
    reject("");
    puts("Oracle SQL marker translation tests passed");
    return 0;
}
