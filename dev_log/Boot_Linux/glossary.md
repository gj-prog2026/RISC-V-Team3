# Glossary

Terms I learnt while debugging the Linux boot.

## Timing analysis

| Term | Meaning |
|---|---|
| **Slack** | total spare time a signal has before it would break the timing |
| **TNS** | total negative slacks. 0 if no paths fail |
| **0C vs 85C** | different temperature simulation-> because silicon runs slower in high temp so Quartus simulate that as well |

## Second bug - terms learnt

### RCU - Read-Copy-Update

1. many readers may read the dame file at once without locks
2. if a writer is to write, it creates a copyand make the changes on the copy. it then switches the pointer so that the readers can see the new file
3. but because old file might be read by some readers, before discarding it, CPU needs to wait until it is confirmed no readers are reading at a point (qiuescent state). this period of waiting time is "grace period"

### Tick

in Linux, this is a one-time pulse fired as a timer interrupt (which is the topic focused on fixing in 2nd stall)