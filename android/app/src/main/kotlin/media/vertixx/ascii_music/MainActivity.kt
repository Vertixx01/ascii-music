package media.vertixx.ascii_music

import com.ryanheise.audioservice.AudioServiceActivity

// AudioServiceActivity keeps one Flutter engine for the activity and the playback service,
// so music and the media notification carry on when the app is in the background.
class MainActivity : AudioServiceActivity()
