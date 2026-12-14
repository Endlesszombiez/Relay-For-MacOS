// Package demo is an immutable, synthetic phone. Swift owns simulated replies.
package demo

import "time"

type Message struct {
	ID       string `json:"id"`
	Thread   string `json:"thread"`
	Sender   string `json:"sender"`
	Outgoing bool   `json:"outgoing"`
	Text     string `json:"text"`
	SentAtMs int64  `json:"sentAtMs"`
	Order    int    `json:"order"`
	Media    string `json:"media,omitempty"`
}

type Thread struct {
	ID       string   `json:"id"`
	Title    string   `json:"title"`
	Members  []string `json:"members"`
	Route    string   `json:"route"`
	Archived bool     `json:"archived"`
	Latest   Message  `json:"latest"`
}

type Page struct {
	Items []Message `json:"items"`
	Next  string    `json:"next,omitempty"`
}

type Inbox struct {
	Threads []Thread
	pages   map[string]map[string]Page
}

type line struct {
	minute       int
	sender, text string
}

func New() *Inbox {
	inbox := &Inbox{pages: make(map[string]map[string]Page)}
	base := time.Date(2026, 12, 14, 14, 0, 0, 0, time.UTC)
	add := func(id, title, route string, members []string, lines ...line) {
		messages := make([]Message, len(lines))
		for i, l := range lines {
			m := Message{ID: id + "-" + string(rune('a'+i)), Thread: id, Sender: l.sender, Outgoing: l.sender == "You", Text: l.text,
				SentAtMs: base.Add(time.Duration(l.minute) * time.Minute).UnixMilli(), Order: i}
			if route == "MMS" && i == 1 {
				m.Media = "unavailable"
			}
			messages[i] = m
		}
		inbox.Threads = append(inbox.Threads, Thread{id, title, members, route, id == "studio", messages[len(lines)-1]})
		pages := map[string]Page{"": {Items: messages}}
		if len(messages) > 5 {
			// Overlap by one message, including a pair with identical text and time.
			cut := len(messages) - 5
			pages[""] = Page{messages[cut:], "older"}
			pages["older"] = Page{Items: messages[:cut+1]}
		}
		if id == "studio" {
			pages[""] = Page{messages, "stalled"}
			pages["stalled"] = Page{messages[:1], "stalled"}
		}
		inbox.pages[id] = pages
	}
	add("trail", "Trail crew", "RCS", []string{"Maya Chen", "Theo Brooks"},
		line{-1460, "Theo Brooks", "Anyone up for a hike on Saturday?"},
		line{-1458, "You", "Count me in."},
		line{-1457, "Maya Chen", "Let’s do the ridge loop."},
		line{-1456, "Theo Brooks", "Yes!"},
		line{-1456, "Theo Brooks", "Yes!"},
		line{35, "Maya Chen", "What time should we meet at the trailhead?"},
		line{39, "You", "How about 8? We’ll have the ridge to ourselves."},
		line{41, "Theo Brooks", "Works for me. I’ll bring coffee."},
		line{43, "You", "Perfect. I’ve got the map and snacks."},
		line{46, "Maya Chen", "See you both at the north lot!"})
	add("jules", "Jules Park", "RCS", []string{"Jules Park"},
		line{-43, "Jules Park", "I found that record you were looking for."},
		line{-35, "You", "The live one from Dublin?"},
		line{12, "Jules Park", "That’s the one! I’ll bring it over."})
	add("nora", "Nora Ellis", "MMS", []string{"Nora Ellis"},
		line{-870, "You", "Did the prints turn out?"},
		line{-832, "Nora Ellis", "My favorite from the roll."})
	add("sam", "Sam Rivera", "SMS", []string{"Sam Rivera"},
		line{-1180, "Sam Rivera", "Got a table by the window."},
		line{-1172, "You", "On my way!"})
	add("book", "Book club", "RCS", []string{"Lou Bell", "Avery Reed", "Kit Yang"},
		line{-2830, "Lou Bell", "Shall we meet at the library again?"},
		line{-2820, "Kit Yang", "I booked the reading room for Thursday."})
	add("studio", "Clay studio", "SMS", []string{"Clay studio"},
		line{-11300, "You", "Is the blue bowl ready?"},
		line{-11200, "Clay studio", "Your pottery is ready for pickup."})
	return inbox
}

func (i *Inbox) History(thread, cursor string) (Page, bool) {
	page, ok := i.pages[thread][cursor]
	return page, ok
}
