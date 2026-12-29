      *> A small library for the tests. Each function is a program that passes
      *> its call to EXEC-INTEROP in interop.c.

      *> Moves the character one cell forward.
       IDENTIFICATION DIVISION.
       PROGRAM-ID. MOVE.
       DATA DIVISION.
       WORKING-STORAGE SECTION.
       01 REPLY PIC X(4096).
       PROCEDURE DIVISION.
           CALL "EXEC-INTEROP" USING Z"move" X"00" REPLY
               BY VALUE LENGTH OF REPLY
           GOBACK.
       END PROGRAM MOVE.

      *> Turns the character 90 degrees to its left.
       IDENTIFICATION DIVISION.
       PROGRAM-ID. TURN-LEFT.
       DATA DIVISION.
       WORKING-STORAGE SECTION.
       01 REPLY PIC X(4096).
       PROCEDURE DIVISION.
           CALL "EXEC-INTEROP" USING Z"turn_left" X"00" REPLY
               BY VALUE LENGTH OF REPLY
           GOBACK.
       END PROGRAM TURN-LEFT.

      *> Says whether the cell ahead of the character is free.
       IDENTIFICATION DIVISION.
       PROGRAM-ID. CAN-MOVE.
       DATA DIVISION.
       WORKING-STORAGE SECTION.
       01 REPLY PIC X(4096).
       PROCEDURE DIVISION.
           CALL "EXEC-INTEROP" USING Z"can_move" X"00" REPLY
               BY VALUE LENGTH OF REPLY
           IF REPLY = "true"
               MOVE 1 TO RETURN-CODE
           ELSE
               MOVE 0 TO RETURN-CODE
           END-IF
           GOBACK.
       END PROGRAM CAN-MOVE.
