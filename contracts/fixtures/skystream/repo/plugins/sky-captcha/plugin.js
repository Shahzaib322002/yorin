// Synthetic SkyStream plugin for Yorin's tests: needs a captcha, which Yorin can't show.
async function search(query, cb) {
  const token = await solveCaptcha("0x4AAAAAAAfixture", "https://captcha.sky.example.test/");
  cb({
    success: true,
    data: [new MultimediaItem({ title: query, url: "https://captcha.sky.example.test/" + token, posterUrl: "" })],
  });
}
