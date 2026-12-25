"""Keep movie attachments in the local, user-reviewed Share path."""
import plistlib
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]


class ShareMovieTests(unittest.TestCase):
    def test_share_extension_accepts_one_movie_and_still_accepts_other_inputs(self):
        info = plistlib.loads((ROOT / "SAV-EShareExtension/Info.plist").read_bytes())
        rule = info["NSExtension"]["NSExtensionAttributes"]["NSExtensionActivationRule"]
        self.assertEqual(rule.get("NSExtensionActivationSupportsMovieWithMaxCount"), 1)
        for key in ("ImageWithMaxCount", "WebURLWithMaxCount", "Text"):
            self.assertTrue(rule["NSExtensionActivationSupports" + key])

    def test_local_movie_cannot_fall_through_to_url_or_cloud_analysis(self):
        source = (ROOT / "SAV-EShareExtension/ShareViewController.swift").read_text()
        entry = source.split("private func extractAndParse() async {", 1)[1]
        before_url = entry.split("UTType.url.identifier", 1)[0]
        self.assertIn("UTType.movie.identifier", before_url)
        self.assertRegex(before_url, r"await analyzeSharedMovie\([^\n]+\)\s*return")
        handler = source.split("private func analyzeSharedMovie(", 1)[1].split("\n    private ", 1)[0]
        self.assertIn("shareSessionStillMatches", handler)
        self.assertIn("reviewCandidates", handler)
        local = (ROOT / "SAV-EShared/SocialMovieAnalysis.swift").read_text()
        for word in ("URLSession", "capturePlan(", "saveConfirmedPlace(", "sourceURL: url", "AVAssetExportSession"):
            self.assertNotIn(word, handler + local)

    def test_video_progress_and_receipt_describe_only_the_processed_data(self):
        code = (ROOT / "SAV-EShareExtension/ShareViewController.swift").read_text()
        self.assertRegex(code, r"isMovieInput = true\s+await analyzeSharedMovie")
        self.assertRegex(code, r"if isMovieInput \{\s*readingMovieView")
        self.assertIn("share.capture.movieLoading", code)
        self.assertIn("Audio isn’t analyzed", code)
        self.assertIn("Video not saved", code)

    def test_visual_share_receipt_does_not_ask_to_confirm_again(self):
        code = (ROOT / "SAV-EShareExtension/ShareViewController.swift").read_text()
        receipt = code.split("private var savedConfirmationView:", 1)[1].split("private var savedConfirmationTitle:", 1)[0]
        self.assertRegex(receipt, r"if !isMovieInput && sharedScreenshotThumbnail == nil \{\s*ShareCaptureFooter\(\)")
        self.assertIn("Place names saved from the screenshot", receipt)
        self.assertIn("share.capture.screenshotLoading", code)

    def test_bare_image_uses_visual_checks_before_the_looser_caption_parser(self):
        code = (ROOT / "SAV-EShareExtension/ShareViewController.swift").read_text()
        body = code.split("private func sharedImageReviewCandidates(", 1)[1].split("\n    private ", 1)[0]
        before_parser = body.split("let parser = SocialPlaceParser()", 1)[0]
        self.assertIn("editableVisualCandidates(from: ocrLines)", before_parser)
        self.assertIn("return [sharedImageSourceOnlyReviewCandidate(", before_parser)
        self.assertIn("return matches.map { visualReviewCandidate(", before_parser)
        visual = code.split("private func visualReviewCandidate(", 1)[1].split("\n    private ", 1)[0]
        self.assertIn("fallbackCategory(from: match.categoryContext)", visual)
