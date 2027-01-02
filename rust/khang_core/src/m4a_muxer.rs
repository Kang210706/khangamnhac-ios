//! Pure-Rust ADTS AAC -> ISO BMFF M4A (`ftyp` + `moov` + `mdat`) remuxer.
//! Zero external dependencies and zero `ffmpeg.exe` spawn overhead.

const SAMPLE_RATES: [u32; 13] = [
    96000, 88200, 64000, 48000, 44100, 32000, 24000, 22050, 16000, 12000, 11025, 8000, 7350,
];

#[derive(Debug)]
struct AdtsStream {
    audio_object_type: u8,
    sample_rate_idx: u8,
    sample_rate: u32,
    channels: u8,
    sample_sizes: Vec<u32>,
    payload: Vec<u8>,
}

/// Strip one or more leading ID3v2 tags present on YouTube HLS ADTS audio segments.
pub fn strip_id3v2_prefix(mut buf: &[u8]) -> &[u8] {
    while buf.len() >= 10 && &buf[0..3] == b"ID3" {
        let flags = buf[5];
        let footer_len = if (flags & 0x10) != 0 { 10 } else { 0 };
        let size = (((buf[6] as usize) & 0x7f) << 21)
            | (((buf[7] as usize) & 0x7f) << 14)
            | (((buf[8] as usize) & 0x7f) << 7)
            | ((buf[9] as usize) & 0x7f);
        let total = 10usize.saturating_add(size).saturating_add(footer_len);
        if total > buf.len() {
            break;
        }
        buf = &buf[total..];
    }
    buf
}

fn extract_adts_frames(segments: &[Vec<u8>]) -> Result<AdtsStream, String> {
    let total_input: usize = segments.iter().map(|s| s.len()).sum();
    let mut payload = Vec::with_capacity(total_input);
    let mut sample_sizes = Vec::with_capacity(total_input / 300 + 64);

    let mut audio_object_type: u8 = 2;
    let mut sample_rate_idx: u8 = 4;
    let mut sample_rate: u32 = 44100;
    let mut channels: u8 = 2;
    let mut configured = false;

    for seg in segments {
        let data = strip_id3v2_prefix(seg);
        let mut pos = 0usize;
        while pos + 7 <= data.len() {
            // Syncword: 12 bits 0xFFF, layer bits (bits 1..2 of byte 1) must be 00.
            if data[pos] != 0xff || (data[pos + 1] & 0xf6) != 0xf0 {
                pos += 1;
                continue;
            }
            let protection_absent = data[pos + 1] & 0x01;
            let header_len = if protection_absent == 1 { 7 } else { 9 };
            let frame_len = (((data[pos + 3] & 0x03) as usize) << 11)
                | ((data[pos + 4] as usize) << 3)
                | (((data[pos + 5] >> 5) as usize) & 0x07);

            if frame_len < header_len || pos + frame_len > data.len() {
                pos += 1;
                continue;
            }

            if !configured {
                let profile_minus_1 = (data[pos + 2] >> 6) & 0x03;
                let sr_idx = (data[pos + 2] >> 2) & 0x0f;
                let ch = ((data[pos + 2] & 0x01) << 2) | ((data[pos + 3] >> 6) & 0x03);
                if (sr_idx as usize) >= SAMPLE_RATES.len() || ch == 0 {
                    pos += 1;
                    continue;
                }
                audio_object_type = profile_minus_1 + 1;
                sample_rate_idx = sr_idx;
                sample_rate = SAMPLE_RATES[sr_idx as usize];
                channels = ch;
                configured = true;
            }

            let raw_start = pos + header_len;
            let raw_end = pos + frame_len;
            let raw = &data[raw_start..raw_end];
            payload.extend_from_slice(raw);
            sample_sizes.push(raw.len() as u32);
            pos = raw_end;
        }
    }

    if sample_sizes.is_empty() {
        return Err("No valid ADTS AAC frames found in HLS segments".to_string());
    }

    Ok(AdtsStream {
        audio_object_type,
        sample_rate_idx,
        sample_rate,
        channels,
        sample_sizes,
        payload,
    })
}

fn push_box(out: &mut Vec<u8>, box_type: &[u8; 4], content: &[u8]) {
    let size = (8 + content.len()) as u32;
    out.extend_from_slice(&size.to_be_bytes());
    out.extend_from_slice(box_type);
    out.extend_from_slice(content);
}

fn push_full_box(out: &mut Vec<u8>, box_type: &[u8; 4], version: u8, flags: u32, content: &[u8]) {
    let size = (12 + content.len()) as u32;
    out.extend_from_slice(&size.to_be_bytes());
    out.extend_from_slice(box_type);
    out.push(version);
    out.extend_from_slice(&flags.to_be_bytes()[1..4]);
    out.extend_from_slice(content);
}

fn push_desc(out: &mut Vec<u8>, tag: u8, payload: &[u8]) {
    out.push(tag);
    // Standard ISO 14496-1 4-byte extended descriptor length (matches FFmpeg / Apple CoreAudio).
    debug_assert!(payload.len() < 128);
    out.extend_from_slice(&[0x80, 0x80, 0x80, payload.len() as u8]);
    out.extend_from_slice(payload);
}

fn build_ftyp() -> Vec<u8> {
    let mut c = Vec::with_capacity(20);
    c.extend_from_slice(b"M4A ");
    c.extend_from_slice(&0x00000200u32.to_be_bytes());
    c.extend_from_slice(b"M4A ");
    c.extend_from_slice(b"isom");
    c.extend_from_slice(b"iso2");
    let mut out = Vec::with_capacity(28);
    push_box(&mut out, b"ftyp", &c);
    out
}

fn build_esds(stream: &AdtsStream, avg_bitrate: u32) -> Vec<u8> {
    let asc0 = (stream.audio_object_type << 3) | (stream.sample_rate_idx >> 1);
    let asc1 = ((stream.sample_rate_idx & 0x01) << 7) | (stream.channels << 3);

    let mut dsi = Vec::with_capacity(4);
    push_desc(&mut dsi, 0x05, &[asc0, asc1]);

    let max_bitrate = avg_bitrate.max(128_000).saturating_mul(2);
    let mut dcd_body = Vec::with_capacity(13 + dsi.len());
    dcd_body.push(0x40); // MPEG-4 Audio
    dcd_body.push(0x15); // streamType=5 (audio) << 2 | 1
    dcd_body.extend_from_slice(&[0x00, 0x00, 0x00]); // bufferSizeDB
    dcd_body.extend_from_slice(&max_bitrate.to_be_bytes());
    dcd_body.extend_from_slice(&avg_bitrate.to_be_bytes());
    dcd_body.extend_from_slice(&dsi);

    let mut dcd = Vec::with_capacity(2 + dcd_body.len());
    push_desc(&mut dcd, 0x04, &dcd_body);

    let mut slc = Vec::with_capacity(3);
    push_desc(&mut slc, 0x06, &[0x02]);

    let mut es_body = Vec::with_capacity(3 + dcd.len() + slc.len());
    es_body.extend_from_slice(&0u16.to_be_bytes()); // ES_ID=0 (matches FFmpeg / Apple CoreMedia)
    es_body.push(0x00); // flags
    es_body.extend_from_slice(&dcd);
    es_body.extend_from_slice(&slc);

    let mut es_desc = Vec::with_capacity(2 + es_body.len());
    push_desc(&mut es_desc, 0x03, &es_body);

    let mut out = Vec::with_capacity(12 + es_desc.len());
    push_full_box(&mut out, b"esds", 0, 0, &es_desc);
    out
}

fn build_moov(stream: &AdtsStream, ftyp_len: usize) -> Vec<u8> {
    let frame_count = stream.sample_sizes.len() as u32;
    let duration_units = (frame_count as u64).saturating_mul(1024) as u32;
    let dur_secs = (duration_units as f64) / (stream.sample_rate as f64).max(1.0);
    let avg_bitrate = if dur_secs > 0.0 {
        ((stream.payload.len() as f64 * 8.0) / dur_secs).round() as u32
    } else {
        128_000
    };

    let matrix: [u32; 9] = [
        0x00010000, 0, 0,
        0, 0x00010000, 0,
        0, 0, 0x40000000,
    ];

    // mvhd
    let mut mvhd_c = Vec::with_capacity(96);
    mvhd_c.extend_from_slice(&0u32.to_be_bytes()); // creation_time
    mvhd_c.extend_from_slice(&0u32.to_be_bytes()); // modification_time
    mvhd_c.extend_from_slice(&stream.sample_rate.to_be_bytes());
    mvhd_c.extend_from_slice(&duration_units.to_be_bytes());
    mvhd_c.extend_from_slice(&0x00010000u32.to_be_bytes()); // rate 1.0
    mvhd_c.extend_from_slice(&0x0100u16.to_be_bytes()); // volume 1.0
    mvhd_c.extend_from_slice(&[0u8; 10]); // reserved
    for m in matrix {
        mvhd_c.extend_from_slice(&m.to_be_bytes());
    }
    mvhd_c.extend_from_slice(&[0u8; 24]); // pre_defined
    mvhd_c.extend_from_slice(&2u32.to_be_bytes()); // next_track_id
    let mut mvhd = Vec::with_capacity(108);
    push_full_box(&mut mvhd, b"mvhd", 0, 0, &mvhd_c);

    // tkhd (flags = 3: track enabled + in movie)
    let mut tkhd_c = Vec::with_capacity(80);
    tkhd_c.extend_from_slice(&0u32.to_be_bytes());
    tkhd_c.extend_from_slice(&0u32.to_be_bytes());
    tkhd_c.extend_from_slice(&1u32.to_be_bytes()); // track_id
    tkhd_c.extend_from_slice(&0u32.to_be_bytes()); // reserved
    tkhd_c.extend_from_slice(&duration_units.to_be_bytes());
    tkhd_c.extend_from_slice(&[0u8; 8]); // reserved
    tkhd_c.extend_from_slice(&0u16.to_be_bytes()); // layer
    tkhd_c.extend_from_slice(&0u16.to_be_bytes()); // alternate_group
    tkhd_c.extend_from_slice(&0x0100u16.to_be_bytes()); // volume 1.0
    tkhd_c.extend_from_slice(&0u16.to_be_bytes()); // reserved
    for m in matrix {
        tkhd_c.extend_from_slice(&m.to_be_bytes());
    }
    tkhd_c.extend_from_slice(&0u32.to_be_bytes()); // width
    tkhd_c.extend_from_slice(&0u32.to_be_bytes()); // height
    let mut tkhd = Vec::with_capacity(92);
    push_full_box(&mut tkhd, b"tkhd", 0, 3, &tkhd_c);

    // mdhd
    let mut mdhd_c = Vec::with_capacity(20);
    mdhd_c.extend_from_slice(&0u32.to_be_bytes());
    mdhd_c.extend_from_slice(&0u32.to_be_bytes());
    mdhd_c.extend_from_slice(&stream.sample_rate.to_be_bytes());
    mdhd_c.extend_from_slice(&duration_units.to_be_bytes());
    mdhd_c.extend_from_slice(&0x55c4u16.to_be_bytes()); // und
    mdhd_c.extend_from_slice(&0u16.to_be_bytes());
    let mut mdhd = Vec::with_capacity(32);
    push_full_box(&mut mdhd, b"mdhd", 0, 0, &mdhd_c);

    // hdlr
    let mut hdlr_c = Vec::with_capacity(33);
    hdlr_c.extend_from_slice(&0u32.to_be_bytes());
    hdlr_c.extend_from_slice(b"soun");
    hdlr_c.extend_from_slice(&[0u8; 12]);
    hdlr_c.extend_from_slice(b"SoundHandler\0");
    let mut hdlr = Vec::with_capacity(45);
    push_full_box(&mut hdlr, b"hdlr", 0, 0, &hdlr_c);

    // smhd
    let mut smhd = Vec::with_capacity(16);
    push_full_box(&mut smhd, b"smhd", 0, 0, &[0u8; 4]);

    // dinf -> dref -> url
    let mut url_box = Vec::with_capacity(12);
    push_full_box(&mut url_box, b"url ", 0, 1, &[]);
    let mut dref_c = Vec::with_capacity(4 + url_box.len());
    dref_c.extend_from_slice(&1u32.to_be_bytes());
    dref_c.extend_from_slice(&url_box);
    let mut dref = Vec::with_capacity(12 + dref_c.len());
    push_full_box(&mut dref, b"dref", 0, 0, &dref_c);
    let mut dinf = Vec::with_capacity(8 + dref.len());
    push_box(&mut dinf, b"dinf", &dref);

    // stsd -> mp4a -> esds
    let esds = build_esds(stream, avg_bitrate);
    let mut mp4a_c = Vec::with_capacity(28 + esds.len());
    mp4a_c.extend_from_slice(&[0u8; 6]); // reserved
    mp4a_c.extend_from_slice(&1u16.to_be_bytes()); // data_reference_index
    mp4a_c.extend_from_slice(&[0u8; 8]); // reserved
    mp4a_c.extend_from_slice(&(stream.channels as u16).to_be_bytes());
    mp4a_c.extend_from_slice(&16u16.to_be_bytes()); // sample_size
    mp4a_c.extend_from_slice(&0u16.to_be_bytes()); // pre_defined
    mp4a_c.extend_from_slice(&0u16.to_be_bytes()); // reserved
    mp4a_c.extend_from_slice(&(stream.sample_rate << 16).to_be_bytes());
    mp4a_c.extend_from_slice(&esds);
    let mut mp4a = Vec::with_capacity(8 + mp4a_c.len());
    push_box(&mut mp4a, b"mp4a", &mp4a_c);

    let mut stsd_c = Vec::with_capacity(4 + mp4a.len());
    stsd_c.extend_from_slice(&1u32.to_be_bytes());
    stsd_c.extend_from_slice(&mp4a);
    let mut stsd = Vec::with_capacity(12 + stsd_c.len());
    push_full_box(&mut stsd, b"stsd", 0, 0, &stsd_c);

    // stts (all AAC-LC frames are 1024 PCM samples)
    let mut stts_c = Vec::with_capacity(12);
    stts_c.extend_from_slice(&1u32.to_be_bytes());
    stts_c.extend_from_slice(&frame_count.to_be_bytes());
    stts_c.extend_from_slice(&1024u32.to_be_bytes());
    let mut stts = Vec::with_capacity(24);
    push_full_box(&mut stts, b"stts", 0, 0, &stts_c);

    // Chunk samples (~1.0s / 43 AAC-LC frames per chunk) for Apple CoreMedia / AVPlayer compatibility.
    const FRAMES_PER_CHUNK: usize = 43;
    let total_frames = stream.sample_sizes.len();
    let full_chunks = total_frames / FRAMES_PER_CHUNK;
    let rem_frames = total_frames % FRAMES_PER_CHUNK;

    let mut chunk_rel_offsets = Vec::with_capacity(full_chunks + usize::from(rem_frames > 0));
    let mut running_off: u32 = 0;
    for chunk in stream.sample_sizes.chunks(FRAMES_PER_CHUNK) {
        chunk_rel_offsets.push(running_off);
        for &sz in chunk {
            running_off = running_off.saturating_add(sz);
        }
    }

    // stsc
    let mut stsc_c = Vec::with_capacity(28);
    if full_chunks == 0 {
        stsc_c.extend_from_slice(&1u32.to_be_bytes());
        stsc_c.extend_from_slice(&1u32.to_be_bytes());
        stsc_c.extend_from_slice(&(rem_frames as u32).to_be_bytes());
        stsc_c.extend_from_slice(&1u32.to_be_bytes());
    } else if rem_frames == 0 {
        stsc_c.extend_from_slice(&1u32.to_be_bytes());
        stsc_c.extend_from_slice(&1u32.to_be_bytes());
        stsc_c.extend_from_slice(&(FRAMES_PER_CHUNK as u32).to_be_bytes());
        stsc_c.extend_from_slice(&1u32.to_be_bytes());
    } else {
        stsc_c.extend_from_slice(&2u32.to_be_bytes());
        stsc_c.extend_from_slice(&1u32.to_be_bytes());
        stsc_c.extend_from_slice(&(FRAMES_PER_CHUNK as u32).to_be_bytes());
        stsc_c.extend_from_slice(&1u32.to_be_bytes());
        stsc_c.extend_from_slice(&((full_chunks + 1) as u32).to_be_bytes());
        stsc_c.extend_from_slice(&(rem_frames as u32).to_be_bytes());
        stsc_c.extend_from_slice(&1u32.to_be_bytes());
    }
    let mut stsc = Vec::with_capacity(12 + stsc_c.len());
    push_full_box(&mut stsc, b"stsc", 0, 0, &stsc_c);

    // stsz
    let mut stsz_c = Vec::with_capacity(8 + stream.sample_sizes.len() * 4);
    stsz_c.extend_from_slice(&0u32.to_be_bytes());
    stsz_c.extend_from_slice(&frame_count.to_be_bytes());
    for s in &stream.sample_sizes {
        stsz_c.extend_from_slice(&s.to_be_bytes());
    }
    let mut stsz = Vec::with_capacity(12 + stsz_c.len());
    push_full_box(&mut stsz, b"stsz", 0, 0, &stsz_c);

    // stco (placeholder offsets at the very end of moov; patched below)
    let chunk_count = chunk_rel_offsets.len() as u32;
    let mut stco_c = Vec::with_capacity(4 + chunk_rel_offsets.len() * 4);
    stco_c.extend_from_slice(&chunk_count.to_be_bytes());
    for _ in 0..chunk_rel_offsets.len() {
        stco_c.extend_from_slice(&0u32.to_be_bytes());
    }
    let mut stco = Vec::with_capacity(12 + stco_c.len());
    push_full_box(&mut stco, b"stco", 0, 0, &stco_c);

    // stbl
    let mut stbl_c = Vec::with_capacity(stsd.len() + stts.len() + stsc.len() + stsz.len() + stco.len());
    stbl_c.extend_from_slice(&stsd);
    stbl_c.extend_from_slice(&stts);
    stbl_c.extend_from_slice(&stsc);
    stbl_c.extend_from_slice(&stsz);
    stbl_c.extend_from_slice(&stco);
    let mut stbl = Vec::with_capacity(8 + stbl_c.len());
    push_box(&mut stbl, b"stbl", &stbl_c);

    // minf
    let mut minf_c = Vec::with_capacity(smhd.len() + dinf.len() + stbl.len());
    minf_c.extend_from_slice(&smhd);
    minf_c.extend_from_slice(&dinf);
    minf_c.extend_from_slice(&stbl);
    let mut minf = Vec::with_capacity(8 + minf_c.len());
    push_box(&mut minf, b"minf", &minf_c);

    // mdia
    let mut mdia_c = Vec::with_capacity(mdhd.len() + hdlr.len() + minf.len());
    mdia_c.extend_from_slice(&mdhd);
    mdia_c.extend_from_slice(&hdlr);
    mdia_c.extend_from_slice(&minf);
    let mut mdia = Vec::with_capacity(8 + mdia_c.len());
    push_box(&mut mdia, b"mdia", &mdia_c);

    // trak
    let mut trak_c = Vec::with_capacity(tkhd.len() + mdia.len());
    trak_c.extend_from_slice(&tkhd);
    trak_c.extend_from_slice(&mdia);
    let mut trak = Vec::with_capacity(8 + trak_c.len());
    push_box(&mut trak, b"trak", &trak_c);

    // moov
    let mut moov_c = Vec::with_capacity(mvhd.len() + trak.len());
    moov_c.extend_from_slice(&mvhd);
    moov_c.extend_from_slice(&trak);
    let mut moov = Vec::with_capacity(8 + moov_c.len());
    push_box(&mut moov, b"moov", &moov_c);

    // Patch all stco chunk offsets at the very end of moov to point inside mdat payload.
    let data_offset = (ftyp_len + moov.len() + 8) as u32;
    let patch_base = moov.len() - chunk_rel_offsets.len() * 4;
    for (idx, rel) in chunk_rel_offsets.iter().enumerate() {
        let abs_off = data_offset.saturating_add(*rel);
        let p = patch_base + idx * 4;
        moov[p..p + 4].copy_from_slice(&abs_off.to_be_bytes());
    }
    moov
}

/// Remux raw ADTS HLS audio segments into a seekable M4A container and return `(m4a_bytes, duration_secs)`.
pub fn mux_adts_segments_to_m4a(segments: &[Vec<u8>]) -> Result<(Vec<u8>, f64), String> {
    let stream = extract_adts_frames(segments)?;
    let ftyp = build_ftyp();
    let moov = build_moov(&stream, ftyp.len());
    let mdat_size = (8 + stream.payload.len()) as u32;

    let mut out = Vec::with_capacity(ftyp.len() + moov.len() + 8 + stream.payload.len());
    out.extend_from_slice(&ftyp);
    out.extend_from_slice(&moov);
    out.extend_from_slice(&mdat_size.to_be_bytes());
    out.extend_from_slice(b"mdat");
    out.extend_from_slice(&stream.payload);

    let duration_secs = (stream.sample_sizes.len() as f64 * 1024.0) / (stream.sample_rate as f64);
    Ok((out, duration_secs))
}

#[cfg(test)]
mod tests {
    use super::*;

    fn make_synthetic_adts_frame(payload_len: usize) -> Vec<u8> {
        let frame_len = 7 + payload_len;
        // AAC-LC (profile_minus_1=1), 44100 Hz (sr_idx=4), stereo (ch=2), protection_absent=1
        let mut f = vec![0u8; frame_len];
        f[0] = 0xff;
        f[1] = 0xf1;
        f[2] = (1 << 6) | (4 << 2);
        f[3] = (2 << 6) | ((frame_len >> 11) as u8 & 0x03);
        f[4] = ((frame_len >> 3) & 0xff) as u8;
        f[5] = ((frame_len & 0x07) as u8) << 5 | 0x1f;
        f[6] = 0xfc;
        for (i, b) in f[7..].iter_mut().enumerate() {
            *b = (i as u8).wrapping_mul(17);
        }
        f
    }

    fn make_id3_tag(body_len: usize) -> Vec<u8> {
        let mut v = vec![0u8; 10 + body_len];
        v[0..3].copy_from_slice(b"ID3");
        v[3] = 3;
        v[6] = ((body_len >> 21) & 0x7f) as u8;
        v[7] = ((body_len >> 14) & 0x7f) as u8;
        v[8] = ((body_len >> 7) & 0x7f) as u8;
        v[9] = (body_len & 0x7f) as u8;
        v
    }

    #[test]
    fn test_mux_id3_adts_produces_valid_m4a() {
        let mut seg1 = make_id3_tag(63);
        seg1.extend_from_slice(&make_synthetic_adts_frame(200));
        seg1.extend_from_slice(&make_synthetic_adts_frame(220));
        let mut seg2 = make_id3_tag(63);
        seg2.extend_from_slice(&make_synthetic_adts_frame(180));

        let (m4a, dur) = mux_adts_segments_to_m4a(&[seg1, seg2]).expect("mux must succeed");
        assert_eq!(&m4a[4..8], b"ftyp");
        assert_eq!(&m4a[8..12], b"M4A ");
        assert_eq!(&m4a[12..16], &0x00000200u32.to_be_bytes());
        let moov_len = u32::from_be_bytes([m4a[28], m4a[29], m4a[30], m4a[31]]) as usize;
        assert_eq!(&m4a[32..36], b"moov");
        let stco_off = u32::from_be_bytes([
            m4a[28 + moov_len - 4],
            m4a[28 + moov_len - 3],
            m4a[28 + moov_len - 2],
            m4a[28 + moov_len - 1],
        ]) as usize;
        assert_eq!(stco_off, 28 + moov_len + 8);
        assert_eq!(&m4a[28 + moov_len + 4..28 + moov_len + 8], b"mdat");
        assert_eq!(m4a.len(), stco_off + 200 + 220 + 180);
        // Confirm ISO 14496-1 extended 4-byte descriptor length (0x80 0x80 0x80) inside esds
        assert!(m4a[..28 + moov_len].windows(3).any(|w| w == [0x80, 0x80, 0x80]));
        let expected_dur = (3.0 * 1024.0) / 44100.0;
        assert!((dur - expected_dur).abs() < 1e-6);
    }

    #[test]
    fn test_mux_multi_chunk_stsc_and_stco() {
        let mut seg = Vec::new();
        for i in 0..100 {
            seg.extend_from_slice(&make_synthetic_adts_frame(150 + (i % 10)));
        }
        let (m4a, dur) = mux_adts_segments_to_m4a(&[seg]).expect("multi-chunk mux must succeed");
        let moov_len = u32::from_be_bytes([m4a[28], m4a[29], m4a[30], m4a[31]]) as usize;
        let data_offset = (28 + moov_len + 8) as u32;
        // 100 frames @ 43/chunk = 3 chunks (43, 43, 14) -> 3 entries at tail of moov.
        let c0 = u32::from_be_bytes(m4a[28 + moov_len - 12..28 + moov_len - 8].try_into().unwrap());
        let c1 = u32::from_be_bytes(m4a[28 + moov_len - 8..28 + moov_len - 4].try_into().unwrap());
        let c2 = u32::from_be_bytes(m4a[28 + moov_len - 4..28 + moov_len].try_into().unwrap());
        assert_eq!(c0, data_offset);
        assert!(c1 > c0 && c2 > c1 && (c2 as usize) < m4a.len());
        let expected_c1: u32 = (0..43).map(|i| (150 + (i % 10)) as u32).sum();
        let expected_c2: u32 = (0..86).map(|i| (150 + (i % 10)) as u32).sum();
        assert_eq!(c1 - c0, expected_c1);
        assert_eq!(c2 - c0, expected_c2);
        let expected_dur = (100.0 * 1024.0) / 44100.0;
        assert!((dur - expected_dur).abs() < 1e-6);
    }
}
