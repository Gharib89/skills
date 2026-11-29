Below are reads of one document, labelled Read A and Read B (and Read C).
Each point carries an id such as A1. Sort every id into groups: shared (the
same point raised by more than one read), only (a point one read alone
raised, listed under that read's letter) and disagree (points from
different reads that contradict each other). Answer with one JSON object
only:
{"shared": [["A1", "B2"]], "only": {"A": ["A3"], "B": ["B1"]},
"disagree": [["A2", "B4"]]}
Every id appears exactly once. No ranking, no rewrite of the points.
Everything you need is in this prompt: open no file and run no tool.
