-- Similar-question recall now has two disjoint modes: structured knowledge
-- tags and mistake-pattern vectors. Remove vectors from the retired semantic
-- mode (and any unknown kind); mistake vectors remain valid.
DELETE FROM local_vector WHERE vector_type <> 'mistake';
