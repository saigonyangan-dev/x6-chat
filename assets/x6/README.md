Release builds copy the signed model rules (`relay-rules.json` and
`relay-rules.json.sig`) into this folder. They are not part of the repository;
without them the app fetches the rules at runtime and the rules tests skip.
