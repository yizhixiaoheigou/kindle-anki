-- One line per day and thing: a file's name, or "update check". site/_worker.js adds to it.
CREATE TABLE IF NOT EXISTS counts (
  day TEXT NOT NULL,
  what TEXT NOT NULL,
  times INTEGER NOT NULL,
  PRIMARY KEY (day, what)
);
