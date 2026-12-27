       IDENTIFICATION DIVISION.
       PROGRAM-ID. MAIN.
       DATA DIVISION.
       WORKING-STORAGE SECTION.
       01 WS-FREE PIC 9.
       PROCEDURE DIVISION.
           CALL "MOVE"
           CALL "TURN-LEFT"
           CALL "CAN-MOVE" RETURNING WS-FREE
           IF WS-FREE = 1
               CALL "move"
           END-IF
           DISPLAY "Finished"
           STOP RUN.
