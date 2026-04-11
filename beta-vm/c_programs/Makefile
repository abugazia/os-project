CC = gcc
CFLAGS = -Wall -Wextra
TARGET = log_report

build: $(TARGET).c
	$(CC) $(CFLAGS) -o $(TARGET) $(TARGET).c

run: build
	./beta_log_report.sh

clean:
	rm -f $(TARGET)

.PHONY: build run clean
