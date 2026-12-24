//! Unpacks an answer piece by piece, so a stream arrives while it is sent. A missing end is no error, as with Apple's.

use std::io::{self, Write};

use bytes::Bytes;
use flate2::write::{DeflateDecoder, MultiGzDecoder, ZlibDecoder};

pub enum Decoder {
    Plain,
    Gzip(Box<MultiGzDecoder<Vec<u8>>>),
    /// `deflate` means zlib, but some servers send it without the zlib header. The first two bytes tell.
    Unsure(Vec<u8>),
    Zlib(Box<ZlibDecoder<Vec<u8>>>),
    Raw(Box<DeflateDecoder<Vec<u8>>>),
    /// Packed in a way that nobody asked for and that is not unpacked here.
    Unknown(String),
}

impl Decoder {
    pub fn new(encoding: &str) -> Self {
        let encoding = encoding.to_ascii_lowercase();
        let packings: Vec<&str> = encoding.split(',').map(str::trim).filter(|name| matches!(*name, "gzip" | "x-gzip" | "deflate" | "br" | "zstd")).collect();
        match packings[..] {
            // Some servers write other words here, for example the character set, and pack nothing.
            [] => Decoder::Plain,
            ["gzip" | "x-gzip"] => Decoder::Gzip(Box::new(MultiGzDecoder::new(Vec::new()))),
            ["deflate"] => Decoder::Unsure(Vec::new()),
            _ => Decoder::Unknown(encoding),
        }
    }

    /// One packed byte can stand for a thousand. In small parts Swift can wait in between, and the memory stays small.
    pub fn most_at_once(&self) -> usize {
        if matches!(self, Decoder::Plain) { usize::MAX } else { 1024 }
    }

    pub fn push(&mut self, piece: Bytes) -> io::Result<Bytes> {
        let mut input = piece;
        if let Decoder::Unsure(start) = self {
            start.extend_from_slice(&input);
            if start.len() < 2 {
                return Ok(Bytes::new());
            }
            input = std::mem::take(start).into();
            let is_zlib = input[0] & 0x0f == 8 && input[0] >> 4 <= 7 && u16::from_be_bytes([input[0], input[1]]) % 31 == 0;
            *self = if is_zlib { Decoder::Zlib(Box::new(ZlibDecoder::new(Vec::new()))) } else { Decoder::Raw(Box::new(DeflateDecoder::new(Vec::new()))) };
        }
        let output = match self {
            Decoder::Plain | Decoder::Unsure(_) => return Ok(input),
            Decoder::Unknown(encoding) => return Err(io::Error::other(format!("cannot unpack {encoding}"))),
            Decoder::Gzip(decoder) => unpack(decoder.as_mut(), &input, MultiGzDecoder::get_mut),
            Decoder::Zlib(decoder) => unpack(decoder.as_mut(), &input, ZlibDecoder::get_mut),
            Decoder::Raw(decoder) => unpack(decoder.as_mut(), &input, DeflateDecoder::get_mut),
        };
        output.map(Bytes::from)
    }
}

fn unpack<D: Write>(decoder: &mut D, input: &[u8], output: impl Fn(&mut D) -> &mut Vec<u8>) -> io::Result<Vec<u8>> {
    decoder.write_all(input)?;
    decoder.flush()?;
    Ok(std::mem::take(output(decoder)))
}

#[cfg(test)]
mod tests {
    use super::*;
    use flate2::{Compression, write::DeflateEncoder, write::GzEncoder, write::ZlibEncoder};

    fn packed(name: &str) -> Vec<u8> {
        let data = b"event: a\n\nevent: b\n\n";
        match name {
            "gzip" => { let mut e = GzEncoder::new(Vec::new(), Compression::best()); e.write_all(data).unwrap(); e.finish().unwrap() }
            "zlib" => { let mut e = ZlibEncoder::new(Vec::new(), Compression::best()); e.write_all(data).unwrap(); e.finish().unwrap() }
            _ => { let mut e = DeflateEncoder::new(Vec::new(), Compression::best()); e.write_all(data).unwrap(); e.finish().unwrap() }
        }
    }

    #[test]
    fn unpacks_byte_by_byte() {
        for (name, encoding) in [("gzip", "gzip"), ("zlib", "deflate"), ("raw", "deflate")] {
            let mut decoder = Decoder::new(encoding);
            let mut all = Vec::new();
            for byte in packed(name) {
                all.extend_from_slice(&decoder.push(Bytes::copy_from_slice(&[byte])).unwrap());
            }
            assert_eq!(all, b"event: a\n\nevent: b\n\n", "{name}");
        }
    }

    #[test]
    fn an_unknown_packing_fails_and_other_words_do_not() {
        for encoding in ["br", "zstd", "gzip, br", "gzip, gzip"] {
            assert!(Decoder::new(encoding).push(Bytes::from_static(b"packed")).is_err(), "{encoding}");
        }
        for encoding in ["", "identity", "utf-8"] {
            assert_eq!(Decoder::new(encoding).push(Bytes::from_static(b"plain")).unwrap(), "plain", "{encoding}");
        }
    }

    #[test]
    fn a_flushed_piece_comes_out_at_once() {
        let mut encoder = GzEncoder::new(Vec::new(), Compression::best());
        let mut decoder = Decoder::new("gzip");
        for text in ["one", "two"] {
            encoder.write_all(text.as_bytes()).unwrap();
            encoder.flush().unwrap();
            let sent = std::mem::take(encoder.get_mut());
            assert_eq!(decoder.push(sent.into()).unwrap(), text.as_bytes());
        }
    }

    #[test]
    fn a_cut_answer_gives_what_came_and_a_wrong_one_fails() {
        let data = packed("gzip");
        let mut decoder = Decoder::new("gzip");
        assert!(!decoder.push(Bytes::copy_from_slice(&data[..data.len() - 9])).unwrap().is_empty());
        assert!(Decoder::new("gzip").push(Bytes::from_static(b"not packed at all")).is_err());
    }
}
