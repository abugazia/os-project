#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/wait.h>
#include <unistd.h>

#define MAX_FILES 200

typedef struct {
  char file[256];
  int lines;
  int warnings;
  int criticals;
  char last_timestamp[128];
} Summary;

const char *base_name(const char *path);
void write_summary_to_pipe(int write_fd, Summary *s);
int child_summarize_file(const char *path, int write_fd);
int parse_summary_line(char *line, Summary *s);
int read_all_summaries(int read_fd, Summary rows[], int max_rows);
void update_last_timestamp(const char *line, char *out, size_t out_size);

int main(int argc, char *argv[]) {
  int pipefd[2];
  int i;
  int forked = 0;
  int exited_ok = 0;
  int exited_err = 0;
  Summary rows[MAX_FILES];
  int row_count;
  int total_lines = 0;
  int total_warnings = 0;
  int total_criticals = 0;

  if (argc < 2) {
    fprintf(stderr, "Usage: %s <log_file1> [log_file2 ...]\n", argv[0]);
    return 1;
  }

  if (argc - 1 > MAX_FILES) {
    fprintf(stderr, "Too many files. Max is %d\n", MAX_FILES);
    return 1;
  }

  if (pipe(pipefd) == -1) {
    /* pipe(): parent/children IPC channel */
    perror("pipe");
    return 1;
  }

  for (i = 1; i < argc; i++) {
    /* fork(): one child per input log file */
    pid_t pid = fork();
    if (pid < 0) {
      perror("fork");
      continue;
    }

    if (pid == 0) {
      int child_status;
      /* child writes summary to pipe */
      close(pipefd[0]);
      child_status = child_summarize_file(argv[i], pipefd[1]);
      close(pipefd[1]);
      exit(child_status);
    }

    forked++;
  }

  close(pipefd[1]);
  /* parent reads all child summaries from pipe */
  row_count = read_all_summaries(pipefd[0], rows, MAX_FILES);

  for (i = 0; i < forked; i++) {
    int status;
    /* wait(): collect child exit status */
    if (wait(&status) > 0 && WIFEXITED(status) && WEXITSTATUS(status) == 0) {
      exited_ok++;
    }
    else {
      exited_err++;
    }
  }

  printf("LOG SUMMARY REPORT\n");
  printf("============================================================\n");
  printf("%-20s %-7s %-8s %-9s %s\n", "File", "Lines", "Warnings", "Criticals",
         "Last Entry");
  printf("------------------------------------------------------------\n");

  for (i = 0; i < row_count; i++) {
    total_lines += rows[i].lines;
    total_warnings += rows[i].warnings;
    total_criticals += rows[i].criticals;
    printf("%-20s %-7d %-8d %-9d %s\n", rows[i].file, rows[i].lines,
           rows[i].warnings, rows[i].criticals, rows[i].last_timestamp);
  }

  printf("------------------------------------------------------------\n");
  printf("%-20s %-7d %-8d %-9d\n", "TOTAL", total_lines, total_warnings,
         total_criticals);
  printf("============================================================\n");
  printf("CHILDREN: forked=%d exited_ok=%d exited_err=%d\n", forked, exited_ok,
         exited_err);

  return 0;
}

const char *base_name(const char *path) {
  const char *slash = strrchr(path, '/');
  return (slash == NULL) ? path : (slash + 1);
}

void write_summary_to_pipe(int write_fd, Summary *s) {
  char out[1024];
  sprintf(out, "%s|%d|%d|%d|%s\n", s->file, s->lines, s->warnings, s->criticals,
          s->last_timestamp);
  write(write_fd, out, strlen(out));
}

int child_summarize_file(const char *path, int write_fd) {
  FILE *f;
  char line[1024];
  Summary s;

  memset(&s, 0, sizeof(s));
  strcpy(s.file, base_name(path));
  strcpy(s.last_timestamp, "N/A");

  f = fopen(path, "r");
  if (f == NULL) {
    strcpy(s.last_timestamp, "OPEN_ERROR");
    write_summary_to_pipe(write_fd, &s);
    return 1;
  }

  while (fgets(line, sizeof(line), f) != NULL) {
    s.lines++;
    if (strstr(line, "WARNING") != NULL) s.warnings++;
    if (strstr(line, "CRITICAL") != NULL) s.criticals++;
    update_last_timestamp(line, s.last_timestamp, sizeof(s.last_timestamp));
  }

  fclose(f);
  write_summary_to_pipe(write_fd, &s);
  return 0;
}

int parse_summary_line(char *line, Summary *s) {
  char *p;

  p = strtok(line, "|");
  if (p == NULL) return 0;
  strcpy(s->file, p);

  p = strtok(NULL, "|");
  if (p == NULL) return 0;
  s->lines = atoi(p);

  p = strtok(NULL, "|");
  if (p == NULL) return 0;
  s->warnings = atoi(p);

  p = strtok(NULL, "|");
  if (p == NULL) return 0;
  s->criticals = atoi(p);

  p = strtok(NULL, "|\n");
  if (p == NULL) return 0;
  strcpy(s->last_timestamp, p);

  return 1;
}

int read_all_summaries(int read_fd, Summary rows[], int max_rows) {
  FILE *pipe_reader = fdopen(read_fd, "r");
  char line[1024];
  int count = 0;

  if (pipe_reader == NULL) return 0;

  while (fgets(line, sizeof(line), pipe_reader) != NULL) {
    Summary s;
    memset(&s, 0, sizeof(s));
    if (parse_summary_line(line, &s)) {
      if (count < max_rows) {
        rows[count++] = s;
      }
    }
  }

  fclose(pipe_reader);
  return count;
}

void update_last_timestamp(const char *line, char *out, size_t out_size) {
  const char *json_ts;
  char temp[1024];
  char *ts;
  char *next_ts;
  char clean[128];
  int y, mo, d, h, mi, se;
  size_t n;

  json_ts = strstr(line, "\"timestamp\":\"");
  if (json_ts != NULL) {
    json_ts += strlen("\"timestamp\":\"");
    if (sscanf(json_ts, "%127[^\"]", out) == 1) {
      return;
    }
  }

  strcpy(temp, line);
  ts = strtok(temp, " \t\r\n");
  if (ts == NULL) return;

  if (strcmp(ts, "[WARN]") == 0 || strcmp(ts, "[CRIT]") == 0) {
    next_ts = strtok(NULL, " \t\r\n");
    if (next_ts != NULL) {
      ts = next_ts;
    }
  }

  if (ts[0] == '[') {
    ts = ts + 1;
  }

  snprintf(clean, sizeof(clean), "%s", ts);
  n = strlen(clean);
  while (n > 0 && (clean[n - 1] == ']' || clean[n - 1] == ',')) {
    clean[n - 1] = '\0';
    n--;
  }

  if (sscanf(clean, "%4d-%2d-%2dT%2d:%2d:%2dZ", &y, &mo, &d, &h, &mi, &se) == 6) {
    snprintf(out, out_size, "%s", clean);
  }
}
