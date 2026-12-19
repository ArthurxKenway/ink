import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ink/music/music_models.dart';
import 'package:ink/music/ytmusic.dart';

/// Saved answers from YouTube Music (December 2026).
Map<String, dynamic> fixture(String name) => jsonDecode(File('test/fixtures/music/ytm/$name.json').readAsStringSync()) as Map<String, dynamic>;

void main() {
  test('a search for everything: the top result, songs, videos, artists, albums and playlists', () {
    final p = ytmSearchPage(fixture('search_all'));
    final top = p.top as Track;
    expect(top.id, '4D7u5KF7SP8');
    expect(top.title, startsWith('Get Lucky'));
    expect(top.artists, ['Daft Punk', 'Pharrell Williams', 'Nile Rodgers']);
    expect(top.duration, const Duration(minutes: 6, seconds: 10));
    expect(top.video, isFalse);
    expect(p.songs.map((t) => t.id), contains('Rgrt_8mXrK8'));
    expect(p.songs.first.plays, '1.9B plays');
    expect(p.videos.map((t) => t.id), contains('XPFJOMBmn0E'));
    expect(p.artists.map((a) => a.name), ['Daft Punk', 'Pharrell Williams']);
    expect(p.artists.first.id, 'UCRr1xG_2WIDs18a6cIiCxeA');
    expect(p.artists.first.note, '75.3M monthly audience');
    expect(p.artists.first.art, contains('=w544-h544'));
    expect(p.albums.first.id, 'MPREb_d4qo52OmMjS');
    expect(p.albums.first.note, 'Single · 2022');
    expect(p.albums.first.subtitle, 'Daft Punk Experience, Zico Oliveira');
    expect(p.playlists.length, greaterThanOrEqualTo(4));
    expect(p.playlists.first.kind, TrackListKind.online);
    expect(p.songs.followedBy(p.videos).any((t) => t.title.contains('Entrepreneur')), isFalse, reason: 'podcast episodes are left out');
    expect(ytmArtistIds['nile rodgers'], 'UCThde8ccpEr6sP8dIHZ-ceQ');
  });

  test('a song search gives 20 songs with albums, and a next page', () {
    final p = ytmSearchPage(fixture('search_songs'));
    expect(p.songs.length, 20);
    final first = p.songs.first;
    expect(first.album, 'Random Access Memories');
    expect(first.albumId, 'MPREb_K8qWMWVqXGi');
    expect(first.art, startsWith('https://'));
    expect(p.more, isNotNull);
    final next = ytmSearchPage(fixture('search_songs_more'));
    expect(next.songs.length, 20);
    // Pages overlap a little; the service drops the repeats.
    expect(next.songs.map((t) => t.id).toSet().difference(p.songs.map((t) => t.id).toSet()).length, greaterThan(15));
    expect(ytmSearchPage(fixture('search_videos')).videos.length, greaterThan(10));
  });

  test('suggestions', () {
    final s = ytmSuggestions(fixture('suggest'));
    expect(s.first, 'daft punk');
    expect(s, contains('daft punk instant crush'));
  });

  test('an artist page', () {
    final a = ytmArtistPage(fixture('artist'), 'UCRr1xG_2WIDs18a6cIiCxeA');
    expect(a.artist.name, 'Daft Punk');
    expect(a.about, startsWith('Daft Punk were a French electronic music duo'));
    expect(a.subscribers, '7.24M');
    expect(a.top.length, 5);
    expect(a.top.every((t) => t.artist.isNotEmpty), isTrue);
    expect(a.allSongs, startsWith('VL'));
    expect(a.shelves.map((s) => s.title), containsAll(['Albums', 'Singles & EPs', 'Videos', 'Fans might also like']));
    expect(a.albums.map((l) => l.title), contains('Random Access Memories'));
    final fans = a.shelves.firstWhere((s) => s.title == 'Fans might also like').items;
    expect(fans.first, isA<Artist>());
    expect((fans.first as Artist).id, startsWith('UC'));
    final videos = a.shelves.firstWhere((s) => s.title == 'Videos').items;
    expect(videos.first, isA<Track>());
    expect((videos.first as Track).video, isTrue);
  });

  test('album and playlist pages', () {
    final al = ytmListPage(fixture('album'), 'MPREb_d4qo52OmMjS');
    expect(al.title, 'Get Lucky');
    expect(al.kind, TrackListKind.album);
    expect(al.subtitle, 'Daft Punk Experience, Zico Oliveira');
    expect(al.tracks.single.id, '3Bizf3RNcEE');
    expect(al.tracks.single.duration, const Duration(minutes: 3, seconds: 25));
    expect(al.tracks.single.artist, 'Daft Punk Experience, Zico Oliveira');
    expect(al.tracks.single.trackNo, 1);
    expect(al.tracks.single.albumId, 'MPREb_d4qo52OmMjS');

    final pl = ytmListPage(fixture('playlist'), 'VLRDCLAK5uy_lKSrV3_23yjnOb7UNhGtBoCOyM_rJY5GM');
    expect(pl.title, '2025 Top DJ Lineup');
    expect(pl.kind, TrackListKind.online);
    expect(pl.tracks.length, 50);
    expect(pl.tracks.first.artist, 'David Guetta');
    expect(pl.description, contains('Top DJs'));
  });

  test('pictures are asked for in a sharper size', () {
    expect(bigArt('https://lh3.googleusercontent.com/x=w120-h120-l90-rj'), 'https://lh3.googleusercontent.com/x=w544-h544-l90-rj');
    expect(bigArt('https://i.ytimg.com/vi/x/sddefault.jpg'), 'https://i.ytimg.com/vi/x/sddefault.jpg');
  });
}
