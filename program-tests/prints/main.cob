       IDENTIFICATION DIVISION.
       PROGRAM-ID. MAIN.
       DATA DIVISION.
       WORKING-STORAGE SECTION.
       01 WS-N PIC 9(3) VALUE 5.
       01 WS-P PIC S9(4)V99 COMP-3 VALUE 3.
       01 WS-S PIC X(5) VALUE "A B\C".
       PROCEDURE DIVISION.
           DISPLAY "Hello " WS-N
           CALL "MOVE"
           DISPLAY WS-P WITH NO ADVANCING
           MOVE X"09" TO WS-S(2:1)
           DISPLAY "|" WS-S "|"
           DISPLAY "to stderr" UPON SYSERR
           DISPLAY "one" DISPLAY "two"
           CALL "SHOUT"
           STOP RUN.

       IDENTIFICATION DIVISION.
       PROGRAM-ID. SHOUT.
       PROCEDURE DIVISION.
           DISPLAY "HEY"
           GOBACK.
       END PROGRAM SHOUT.
       END PROGRAM MAIN.
