# Savvy Backend Rules

- **Regression-test-first:** When fixing a user-reported backend bug or security regression, add a failing test under `src/` that reproduces it before fixing it.
- **Deploy:** Requires explicit approval (`railway up --service save-backend --detach`, project `save-backend`).
