package quotes

import "testing"

func TestCatalogNotEmpty(t *testing.T) {
	if Count() == 0 {
		t.Fatal("quote catalog must not be empty")
	}
}

func TestRandomReturnsValidQuote(t *testing.T) {
	for i := 0; i < 100; i++ {
		q := Random()
		if q.Text == "" || q.Author == "" {
			t.Fatalf("Random() returned incomplete quote: %+v", q)
		}
	}
}
