module c3aud_test;
import std, c3aud;

fn void init_playlist(Playlist* p, int count)
{
	p.init();
	for (int i = 0; i < count; i++) p.add_file(string::tformat("/x/track%d.mp3", i), i);
}

fn void expect_order(Playlist* p, uint[] tokens)
{
	assert(p.count() == tokens.len, "%d tracks", p.count());
	foreach (i, &item : p.items) assert(item.token == tokens[i], "token %d at %d", item.token, i);
}

fn void add() @test
{
	Playlist p;
	init_playlist(&p, 3);
	defer p.free();

	assert(!p.add_file("/x/readme.txt", 0));
	assert(p.unprobed_count == 3);

	p.add_file("/x/50%20off.ogg", 1);
	expect_order(&p, { 1, 4, 2, 3 });
	assert(p.items[1].name == "50%20off.ogg");
}

fn void remove() @test
{
	Playlist p;
	init_playlist(&p, 5);
	defer p.free();

	p.set_current(2);
	p.set_frames(&p.items[2], c3aud::AUDIO_SAMPLE_RATE * 65);
	assert(p.items[2].duration_text() == "01:05");
	assert(p.unprobed_count == 4);

	p.select_single(1);
	p.extend_selection(3);
	assert(p.selected_count() == 3);
	p.remove_selected();
	expect_order(&p, { 1, 5 });
	assert(p.current_token == 0);
	assert(p.unprobed_count == 2);

	// Nothing marked: removes the focused track.
	p.clear_selection();
	p.selected_idx = 1;
	p.remove_selected();
	expect_order(&p, { 1 });

	p.remove_at(9);
	p.remove_at(0);
	p.remove_selected();
	assert(p.count() == 0);
	assert(p.selected_idx == -1);
	assert(p.unprobed_count == 0);
}

fn void reorder() @test
{
	Playlist p;
	init_playlist(&p, 5);
	defer p.free();

	p.set_current(0);
	p.select_single(0);
	p.toggle_selected(1);
	p.reorder_selected(4);
	expect_order(&p, { 3, 4, 1, 2, 5 });
	assert(p.current_index() == 2);

	p.reorder_selected(0);
	expect_order(&p, { 1, 2, 3, 4, 5 });
}

fn void filter() @test
{
	Playlist p;
	init_playlist(&p, 12);
	defer p.free();
	p.add_file("/x/Ñandú.mp3", 12);

	// track1, track10, track11
	assert(p.append_filter('1'));
	assert(p.view_count() == 3);
	assert(p.view_to_real_index(1) == 10);
	assert(p.real_to_view_index(5) == -1);
	assert(p.selected_idx == 1);

	p.move_selection(1, true);
	assert(p.selected_idx == 10);
	assert(p.selected_count() == 1);
	p.remove_selected();
	assert(p.view_count() == 2);

	assert(p.backspace_filter());
	assert(!p.backspace_filter());

	// Accents are ignored, and a backspace removes a whole character.
	foreach (char cp : { 'n', 'a', 'n', 'd' }) p.append_filter(cp);
	assert(p.view_count() == 1);
	p.append_filter('u');
	assert(p.view_count() == 1);
	p.backspace_filter();
	p.append_filter(0xFA);
	assert(p.view_count() == 1);
	assert(p.filter_text.len() == 6);
	p.backspace_filter();
	assert(p.filter_text.len() == 4);

	p.clear_filter();
	assert(p.view_count() == 12);
}

fn void shuffle() @test
{
	const int COUNT = 20;
	Playlist p;
	init_playlist(&p, COUNT);
	defer p.free();

	p.set_current(7);
	p.toggle_shuffle();
	assert(p.shuffle_order[p.shuffle_pos] == 7);

	bool[COUNT] played;
	for (int i = 0; i < COUNT; i++) played[p.shuffle_step(1)] = true;
	foreach (idx, was_played : played) assert(was_played, "track %d never played", idx);

	int next = p.shuffle_step(1);
	p.shuffle_step(1);
	assert(p.shuffle_step(-1) == next);

	p.remove_at(3);
	assert(p.shuffle_order.len() == COUNT - 1);
}

fn void invalid_utf8_name() @test
{
	Playlist p;
	p.init();
	defer p.free();

	p.add_file("/x/caf\xe9 song.mp3", 0);
	assert(p.items[0].name == "caf� song.mp3");
	assert(p.items[0].path == "/x/caf\xe9 song.mp3");

	foreach (char cp : { 's', 'o', 'n', 'g' }) p.append_filter(cp);
	assert(p.view_count() == 1);
}
