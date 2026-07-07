// Package quotes holds the (deliberately trivial) business logic of the demo.
package quotes

import "math/rand/v2"

// Quote is a single quotable line.
type Quote struct {
	Text   string `json:"text"`
	Author string `json:"author"`
}

var catalog = []Quote{
	{"Simplicity is prerequisite for reliability.", "Edsger W. Dijkstra"},
	{"Hope is not a strategy.", "SRE proverb"},
	{"Everything fails, all the time.", "Werner Vogels"},
	{"You build it, you run it.", "Werner Vogels"},
	{"The best way to avoid failure is to fail constantly.", "Netflix Chaos Monkey docs"},
	{"Infrastructure as code: because clicking is not a deployment strategy.", "Anonymous platform engineer"},
}

// Random returns a random quote from the catalog.
func Random() Quote {
	return catalog[rand.IntN(len(catalog))]
}

// Count returns the number of quotes available.
func Count() int {
	return len(catalog)
}
